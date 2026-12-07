import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/drama_playback.dart';
import '../services/drama_site_content.dart';
import '../services/drama_sites.dart';
import '../services/js_bridge.dart';
import '../services/local_media_proxy.dart';
import '../services/player_tracks.dart';
import '../services/xbpq_content.dart';
import 'haikuo_js_prelude.dart';
import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'hghubx_site_client.dart';

/// 海阔规则 → 壳站点数据接口（三期：零回落）。
///
/// 一期把规则关在 WebView 运行页里自成一页；二期把声明式规则
/// 适配成 [DramaSiteContentClient]（与 py/jar/js 站同一个接口），
/// 但探针把 JS 子页框架型、选择器链型、pages 小程序型、link 型、
/// HGhubX 挡回运行页——用户 2026-12-05 真机实报小汤圆短剧仍跳
/// 运行页后定版「零回落」：三期删探针分流，任何形态都走本客户
/// 端，分类（一级/二级/筛选）由规则数据驱动，点卡进同一个
/// SeriesDetailPage 页内起播；单项能力实在跑不了的只降级那一
/// 项并中文标明（[haikuoFormNote]），站点本体照常原生打开。
/// 列表/搜索/详情经 QuickJS 桥直跑规则代码（垫片见
/// haikuo_js_prelude.dart：$.require 本地子页、选择器链求值、
/// link 提取、Java 桥子集），播放走 lazy 解析。

/// 一次规则求值：生产走 QuickJS 桥，测试注入假实现。
/// 返回值是桥解出的 result（即垫片回传的结果信封 Map）。
typedef HaikuoEvalFn = Future<dynamic> Function(String script, {int timeoutMs});

/// 跨规则子页解析（适配批 G1b）：按规则标题查它的 pages
/// （path → 代码）。规则以 `hiker://page/<path>?rule=<他规则>`
/// 引用模板生态共享页时，客户端据此把目标规则子页经
/// __HK_XPAGES 注入求值；查不到回空表，prelude 侧回中文错误。
typedef HaikuoXPagesResolver =
    Future<Map<String, String>> Function(String title);

Future<dynamic> _defaultHaikuoEval(String script, {int timeoutMs = 30000}) =>
    JsBridge.evalRaw(script, timeoutMs: timeoutMs);

/// 从程序里解析出的声明式规则数据（rawJson 优先，程序字段兜底）。
class HaikuoRuleData {
  const HaikuoRuleData({
    required this.title,
    required this.url,
    required this.findRule,
    required this.searchFind,
    required this.detailFindRule,
    required this.sdetailFindRule,
    required this.searchUrl,
    required this.preRule,
    required this.ua,
    required this.colType,
    required this.detailColType,
    required this.sdetailColType,
    required this.ruleType,
    required this.classes,
    required this.areas,
    required this.years,
    required this.sorts,
    required this.pages,
    required this.entryPagePath,
    required this.raw,
  });

  final String title;
  final String url;
  final String findRule;
  final String searchFind;
  final String detailFindRule;
  final String sdetailFindRule;
  final String searchUrl;
  final String preRule;
  final String ua;
  final String colType;

  /// 详情页条目默认版式（规则 detail_col_type / sdetail_col_type）：
  /// 详情条目自己没带 col_type 时按它继承（官方文档口径：这两个
  /// 字段是详情面条目的默认 col_type）。未声明时为空串。
  final String detailColType;
  final String sdetailColType;
  final String ruleType;

  /// 分类（class_name/class_url 配对）；为空表示规则没声明分类。
  /// 名称/值带 `/` 路径写法的拆成父子层级（parentId/path），
  /// 壳分类面按规则数据出二级行。
  final List<DramaSiteCategory> classes;

  /// 筛选三件（area_name/area_url、year_*、sort_* 配对），
  /// 壳筛选行与 XBPQ 站同形态呈现（filterGroups/catalogFiltered）。
  final List<XbpqFilterOption> areas;
  final List<XbpqFilterOption> years;
  final List<XbpqFilterOption> sorts;

  /// pages 子页（path → 代码原文）；$.require 与小程序入口都查它。
  final Map<String, String> pages;

  /// 小程序型入口页 path：url 是 `hiker://page/<path>` 时取该页，
  /// 否则取 pages 第一页；没有 pages 时为空串。
  final String entryPagePath;

  /// 规则原始 Map（作 MY_RULE 注入脚本）。
  final Map<String, dynamic> raw;

  bool get isHghubx => ruleType == 'hghubX';

  /// find_rule 是选择器链形态（非 JS、非空）。
  bool get findRuleIsSelector =>
      findRule.isNotEmpty && !haikuoIsJsScript(findRule);

  /// find_rule 是 JS 形态。
  bool get findRuleIsJs => haikuoIsJsScript(findRule);

  /// link 型：没有列表脚本也没有 pages，只有网址本体。
  bool get isLinkForm =>
      findRule.isEmpty && pages.isEmpty && !isHghubx;

  /// pages 小程序型：没有 find_rule、靠 pages 入口页出五面。
  bool get isPagesForm => findRule.isEmpty && pages.isNotEmpty;

  static HaikuoRuleData? tryParse(HaikuoProgram program) {
    var map = <String, dynamic>{};
    final rawText = program.rawJson.trim();
    if (rawText.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawText);
        if (decoded is Map) {
          map = {for (final e in decoded.entries) '${e.key}': e.value};
        }
      } catch (_) {
        map = {};
      }
    }
    String text(String key, [String fallback = '']) {
      final value = map[key];
      if (value == null) return fallback;
      final s = '$value'.trim();
      return s.isEmpty ? fallback : s;
    }

    final names = text('class_name').split('&');
    final urls = text('class_url').split('&');
    final classes = <DramaSiteCategory>[];
    final seen = <String>{};
    final count = names.length > urls.length ? names.length : urls.length;
    for (var i = 0; i < count; i++) {
      final name = i < names.length ? names[i].trim() : '';
      final id = i < urls.length ? urls[i].trim() : '';
      if (name.isEmpty && id.isEmpty) continue;
      final realName = name.isEmpty ? id : name;
      final realId = id.isEmpty ? name : id;
      // 路径写法（名与值段数一致且 ≥2 段）：逐级合成父分类，
      // 叶子带 parentId 与完整 path，壳按层级出二级行。
      final nameSegs = realName.split('/').map((s) => s.trim()).toList();
      final idSegs = realId.split('/').map((s) => s.trim()).toList();
      if (nameSegs.length >= 2 && nameSegs.length == idSegs.length) {
        for (var depth = 1; depth <= nameSegs.length; depth++) {
          final subId = idSegs.sublist(0, depth).join('/');
          if (!seen.add(subId)) continue;
          classes.add(
            DramaSiteCategory(
              subId,
              nameSegs[depth - 1],
              parentId: depth == 1
                  ? ''
                  : idSegs.sublist(0, depth - 1).join('/'),
              path: nameSegs.sublist(0, depth).join('/'),
            ),
          );
        }
        continue;
      }
      if (!seen.add(realId)) continue;
      classes.add(DramaSiteCategory(realId, realName));
    }

    List<XbpqFilterOption> filterPairs(String nameKey, String urlKey) {
      final ns = text(nameKey).split('&');
      final vs = text(urlKey).split('&');
      final out = <XbpqFilterOption>[];
      final n = ns.length > vs.length ? ns.length : vs.length;
      for (var i = 0; i < n; i++) {
        final nm = i < ns.length ? ns[i].trim() : '';
        final vl = i < vs.length ? vs[i].trim() : '';
        if (nm.isEmpty && vl.isEmpty) continue;
        out.add(XbpqFilterOption(nm.isEmpty ? vl : nm, vl.isEmpty ? nm : vl));
      }
      return out;
    }

    final pages = _haikuoParsePages(map['pages']);
    final url = text('url', program.url);
    var entryPagePath = '';
    final pagePrefix = 'hiker://page/';
    if (url.startsWith(pagePrefix) &&
        pages.containsKey(url.substring(pagePrefix.length))) {
      entryPagePath = url.substring(pagePrefix.length);
    } else if (pages.isNotEmpty) {
      entryPagePath = pages.keys.first;
    }

    return HaikuoRuleData(
      title: program.name,
      url: url,
      findRule: text('find_rule', program.script),
      searchFind: text('searchFind', text('searchfind')),
      detailFindRule: text('detail_find_rule'),
      sdetailFindRule: text('sdetail_find_rule'),
      searchUrl: text('search_url'),
      preRule: text('preRule', text('pre_rule')),
      ua: text('ua'),
      colType: text('col_type'),
      detailColType: text('detail_col_type'),
      sdetailColType: text('sdetail_col_type'),
      ruleType: text('type', program.ruleType),
      classes: classes,
      areas: filterPairs('area_name', 'area_url'),
      years: filterPairs('year_name', 'year_url'),
      sorts: filterPairs('sort_name', 'sort_url'),
      pages: pages,
      entryPagePath: entryPagePath,
      raw: map,
    );
  }
}


/// 规则 pages 解析：数组形态与 JSON 字符串形态都认
/// （样本两种写法都有）；path → rule 代码原文。
Map<String, String> _haikuoParsePages(dynamic pagesRaw) {
  dynamic pages = pagesRaw;
  if (pages is String) {
    try {
      pages = jsonDecode(pages);
    } catch (_) {
      return const {};

    }
  }
  if (pages is! List) return const {};
  final out = <String, String>{};
  for (final page in pages) {
    if (page is! Map) continue;
    final path = '${page['path'] ?? ''}'.trim();
    if (path.isEmpty) continue;
    out[path] = '${page['rule'] ?? ''}';
  }
  return out;
}

/// 形态说明（三期零回落）：不再做「能不能进壳」的判定——任何
/// 形态都进壳原生打开；这里只给形态一个中文名与已知单项降级，
/// 供报告与日志点名用，不参与路由。
String haikuoFormNote(HaikuoProgram program) {
  if (program.ruleType == 'hghubX') {
    return 'HGhubX 格式：壳面已原生打开，五面数据等 HGhubX 运行宿主批补齐后逐面点亮';
  }
  final rule = HaikuoRuleData.tryParse(program);
  if (rule == null) return '规则数据解析不出来，按空规则打开';
  if (rule.isLinkForm) return 'link 型：按网址通用提取出卡，详情找不到直链时给中文说明';
  if (rule.isPagesForm) return 'pages 小程序型：入口页模块摊平为数据面';
  if (rule.pages.isNotEmpty && !rule.findRuleIsSelector) {
    return '子页框架型：入口脚本经 \$.require 本地子页执行';
  }
  if (rule.findRuleIsSelector) return '选择器链型：声明链经垫片求值映射';
  final type = rule.ruleType.trim().toLowerCase();
  const knownNonVideo = {
    'novel',
    'audio',
    'comic',
    'book',
    'text',
    'music',
    'listen',
    'reading',
  };
  if (knownNonVideo.contains(type)) {
    return '非影视类型（$type）：站点照常原生打开，内容按卡片/文本呈现';
  }
  return 'JS 驱动型：规则代码经垫片真执行';
}

// ---------------------------------------------------------------------------
// 地址模板（与一期运行时 reloadHome/buildSearchUrl 同口径）
// ---------------------------------------------------------------------------

bool _segmentHasEmbeddedPlaceholder(String base) {
  if (!base.contains('##')) return false;
  final segs = base.split('##');
  for (var i = 1; i < segs.length; i++) {
    final s = segs[i];
    if (RegExp(r'(fyclass|fypage|fyarea|fyyear|fysort|fyAll)').hasMatch(s) &&
        !RegExp(
          r'^(fyclass|fypage|fyarea|fyyear|fysort|fyAll)$',
        ).hasMatch(s.trim())) {
      return true;
    }
  }
  return false;
}

/// 模板代入（substituteTemplates 的 Dart 镜像，常用部分）：
/// [firstPage=…]、fypage@起值@*步长@、fypage@偏移、裸占位、
/// %%→**→关键词、{host}/{变量}。
String haikuoSubstituteTemplate(
  String template, {
  required String cls,
  required int page,
  String keyword = '',
  Map<String, dynamic> vars = const {},
  String hostSource = '',
  String area = '',
  String year = '',
  String sort = '',
}) {
  var out = template;
  if (RegExp(r'^(hiker|js|data|file|blob):', caseSensitive: false)
      .hasMatch(out)) {
    return out;
  }
  final fp = RegExp(r'\[firstPage=([^\]]*)\]').firstMatch(out);
  if (fp != null) {
    if (page == 1) {
      out = fp.group(1)!;
    } else {
      out = out.replaceAll(RegExp(r'\[firstPage=[^\]]*\]'), '');
    }
  }
  out = out.replaceAllMapped(
    RegExp(r'fypage@(-?\d+)@\*(-?\d+)@'),
    (m) => '${int.parse(m.group(1)!) + (page - 1) * int.parse(m.group(2)!)}',
  );
  out = out.replaceAllMapped(
    RegExp(r'fypage@(-?\d+)(?!@)'),
    (m) => '${page + int.parse(m.group(1)!)}',
  );
  out = out.replaceAll(RegExp(r'\bfypage\b'), '$page');
  out = out.replaceAll(RegExp(r'\bfyclass\b'), cls);
  out = out.replaceAll(RegExp(r'\bfyarea\b'), area);
  out = out.replaceAll(RegExp(r'\bfyyear\b'), year);
  out = out.replaceAll(RegExp(r'\bfysort\b'), sort);
  out = out.replaceAll('fyAll', cls);
  out = out.replaceAll('%%', '**');
  if (out.contains('**')) out = out.split('**').join(keyword);
  out = out.replaceAllMapped(RegExp(r'\{([A-Za-z_][\w]*)\}'), (m) {
    final name = m.group(1)!;
    if (name == 'host') {
      final hostMatch = RegExp(
        r'^https?://([^/:?#]+)',
      ).firstMatch(hostSource);
      if (hostMatch != null) return hostMatch.group(1)!;
      final v = vars['host'];
      return v == null || '$v'.isEmpty ? m.group(0)! : '$v';
    }
    final v = vars[name];
    return v == null || '$v'.isEmpty ? m.group(0)! : '$v';
  });
  return out;
}

/// 列表页 MY_URL（一期 reloadHome＋翻页的形态）：分段形态重建
/// `基址##分类##页##排序##地区##年份`（运行时分段序：非空的
/// 筛选尾段才追加，脚本按位自取），模板形态整条代入，其余在
/// 原址后挂分段。规则脚本按分段自取分类/页码/筛选，与运行时
/// reloadHome 一致。
String haikuoCatalogUrl(
  HaikuoRuleData rule,
  String cls,
  int page, {
  Map<String, dynamic> vars = const {},
  String area = '',
  String year = '',
  String sort = '',
}) {
  final base = rule.url;
  if (_segmentHasEmbeddedPlaceholder(base)) {
    return haikuoSubstituteTemplate(
      base,
      cls: cls,
      page: page,
      vars: vars,
      hostSource: rule.url,
      area: area,
      year: year,
      sort: sort,
    );
  }
  final tail = StringBuffer()
    ..write('##$cls##$page');
  if (sort.isNotEmpty) tail.write('##$sort');
  if (area.isNotEmpty) tail.write('##$area');
  if (year.isNotEmpty) tail.write('##$year');
  if (base.contains('##') || base.isEmpty || base.startsWith('hiker://')) {
    return 'hiker://empty$tail';
  }
  return '$base$tail';
}

/// 搜索页 MY_URL（一期 buildSearchUrl 形态）。
String haikuoSearchUrl(HaikuoRuleData rule, String keyword, int page) {
  final searchUrl = rule.searchUrl;
  if (searchUrl.isEmpty) {
    return 'hiker://empty?word=${Uri.encodeComponent(keyword)}&page=$page';
  }
  var out = searchUrl.split('**').join(keyword);
  out = out.replaceAll(RegExp(r'\bfypage\b'), '$page');
  out = out.replaceAll('fyAll', '');
  out = out.replaceAll(RegExp(r'\bfyclass\b'), '');
  if (out.startsWith('/') && !out.startsWith('//')) {
    final origin = RegExp(r'^https?://[^/]+').firstMatch(rule.url);
    if (origin != null) out = '${origin.group(0)}$out';
  }
  return out;
}

// ---------------------------------------------------------------------------
// 条目字段（一期运行时 itemPic/itemTitle/itemDesc/colTypeOf 同口径）
// ---------------------------------------------------------------------------

String haikuoItemTitle(Map item) =>
    _cleanText('${item['title'] ?? item['name'] ?? ''}');

String haikuoItemDesc(Map item) =>
    _cleanText('${item['desc'] ?? item['remarks'] ?? item['note'] ?? ''}');

String _haikuoItemPicRaw(Map item) =>
    '${item['pic'] ?? item['img'] ?? item['cover'] ?? item['pic_url'] ?? ''}'
        .trim();

/// 图片地址后缀解析（官方 help_link 图片后缀全集）：`@headers={JSON}`
/// 与 `@Referer=`/`@User-Agent=`/`@Cookie=` 老式头（值到下一 `@`
/// 标记或串尾）拆成头表；`@js=` 加工段原生侧无承接、只截断。
/// 回 (净地址, 头表)。此前 [haikuoItemPic] 把后缀整段截掉、头
/// 一并丢弃（带头回值承接修复批 2026-12-07 改为解析成表）。
(String, Map<String, String>) haikuoSplitPicHeaders(String raw) {
  var pic = raw.trim();
  final headers = <String, String>{};
  final headersIdx = pic.indexOf('@headers=');
  if (headersIdx >= 0) {
    final jsonStart = pic.indexOf('{', headersIdx);
    if (jsonStart > 0) {
      var depth = 0;
      var end = -1;
      for (var i = jsonStart; i < pic.length; i++) {
        if (pic[i] == '{') depth++;
        if (pic[i] == '}') {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end > jsonStart) {
        try {
          final decoded = jsonDecode(pic.substring(jsonStart, end + 1));
          if (decoded is Map) {
            for (final e in decoded.entries) {
              headers['${e.key}'] = '${e.value}';
            }
          }
        } catch (_) {}
        pic = (pic.substring(0, headersIdx) + pic.substring(end + 1)).trim();
      }
    }
  }
  pic = pic.replaceAllMapped(RegExp(r'@(Referer|User-Agent|Cookie)=([^@]*)'), (
    m,
  ) {
    final value = m.group(2)!.trim();
    if (value.isNotEmpty) headers.putIfAbsent(m.group(1)!, () => value);
    return '';
  });
  final jsIdx = pic.indexOf('@js=');
  if (jsIdx > 0) pic = pic.substring(0, jsIdx);
  return (haikuoStripFlags(pic).trim(), headers);
}

String haikuoItemPic(Map item) {
  final pic = _haikuoItemPicRaw(item);
  if (pic.isEmpty) return '';
  if (pic.contains('#ignoreImg=true#')) return '';
  return haikuoSplitPicHeaders(pic).$1;
}

/// 条目图片的请求头（`@headers=`/`@Referer=` 等后缀拆出，见
/// [haikuoSplitPicHeaders]）：原生侧条目模型暂无图片头字段，
/// 先在解析层成表可取，不再被整段丢弃。
Map<String, String> haikuoItemPicHeaders(Map item) {
  final pic = _haikuoItemPicRaw(item);
  if (pic.isEmpty || pic.contains('#ignoreImg=true#')) return const {};
  return haikuoSplitPicHeaders(pic).$2;
}

String haikuoItemUrl(Map item) => '${item['url'] ?? item['link'] ?? ''}'.trim();

String haikuoItemColType(Map item) =>
    '${item['col_type'] ?? item['colType'] ?? ''}'.trim();

/// 条目地址里的 lazyRule 代码（`@lazyRule=.js:<代码>` 形态）；
/// 没有回 null。前缀剥离口径与播放解析的 lazy 分支一致
/// （`.js:`/`js:` 前缀、全角 ＆ 还原）。
String? haikuoLazyCodeOf(String url) {
  final idx = url.indexOf('@lazyRule=');
  if (idx < 0) return null;
  var code = url.substring(idx + '@lazyRule='.length).replaceAll('＆', '&');
  if (code.startsWith('.js:')) code = code.substring(4);
  if (code.startsWith('js:')) code = code.substring(3);
  code = code.trim();
  return code.isEmpty ? null : code;
}

/// lazy 代码里以字面量写死的 putMyVar 赋值（变量名 → 值集合）。
/// 变量驱动型规则的分类/页码状态全靠它落变量：分类变量靠入参
/// 写（非字面量），页码变量在切分类时以字面量复位——壳靠这张
/// 表认出规则的页码状态所在（见 _harvestCats 的页码变量学习）。
Map<String, Set<String>> haikuoLazyLiteralWrites(String code) {
  final out = <String, Set<String>>{};
  final re = RegExp(
    r'''putMyVar\(\s*['"]([^'"]+)['"]\s*,\s*(?:['"]([^'"]*)['"]|(-?\d+))\s*\)''',
  );
  for (final m in re.allMatches(code)) {
    out
        .putIfAbsent(m.group(1)!, () => <String>{})
        .add(m.group(2) ?? m.group(3) ?? '');
  }
  return out;
}

/// 翻页 lazy 的「变量名|当前页」实参形态（渲染层通用约定）：
/// lazy 代码里带这个实参的是翻页钮，不是分类导航。
final RegExp haikuoPagerArgRe = RegExp(r'''['"]([A-Za-z_][\w]*)\|(\d+)['"]''');

String _cleanText(String raw) {
  var text = raw.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '');
  return decodeHaikuoEntities(text).trim();
}

/// HTML 实体解码（一期 decodeEntities 的常用子集）。
String decodeHaikuoEntities(String raw) {
  var out = raw
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
    return String.fromCharCode(code);
  });
  out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
    return String.fromCharCode(code);
  });
  return out.replaceAll('&amp;', '&');
}

/// 海阔取流兜底 UA：规则没声明 UA、也没给 `@headers` 时用它去要分片。
const defaultHaikuoPlayUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

/// saveFile 文件按扩展名给内容类型：与运行页 `_savedFileContentType`
/// 同表（m3u8 给播放器、字幕/文本给文本、图片给图片），另补视频/
/// 音频常见后缀，其余按字节流。
String haikuoSavedFileMime(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.m3u8')) return 'application/vnd.apple.mpegurl';
  if (lower.endsWith('.json')) return 'application/json';
  if (lower.endsWith('.srt') ||
      lower.endsWith('.vtt') ||
      lower.endsWith('.txt') ||
      lower.endsWith('.lrc')) {
    return 'text/plain';
  }
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.mp4')) return 'video/mp4';
  if (lower.endsWith('.ts')) return 'video/mp2t';
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.m4a')) return 'audio/mp4';
  return 'application/octet-stream';
}

/// 是不是媒体直链（路径段以常见媒体扩展名结尾，查询/标记前判定；
/// 另认尾旗标语义：#isVideo=true# 强制算视频、#ignoreVideo=true#
/// 强制不算——官方 help_tag 口径）。
bool haikuoIsMediaUrl(String url) {
  var u = url.trim();
  if (u.isEmpty) return false;
  if (haikuoHasFlag(u, 'ignoreVideo')) return false;
  if (haikuoHasFlag(u, 'isVideo')) return true;
  final hash = u.indexOf('#');
  if (hash > 0) u = u.substring(0, hash);
  final at = u.indexOf('@');
  if (at > 0) u = u.substring(0, at);
  return RegExp(
    r'\.(m3u8|mp4|mkv|avi|mov|flv|webm|mp3|m4a|aac|flac|wav|ts)(\?|$)',
    caseSensitive: false,
  ).hasMatch(u);
}

/// 海阔/TVBox 的页面旗标名（与壳内运行时的 PAGE_FLAG_RE 同一份口径）。
const haikuoPageFlags = <String>{
  'noLoading',
  'noHistory',
  'noRecordHistory',
  'noRefresh',
  'noPre',
  'autoPage',
  'autoCache',
  'cacheOnly',
  'background',
  'pre',
  'immersiveTheme',
  'fullTheme',
  'readTheme',
  'gameTheme',
  'originalSize',
  'ignoreVideo=true',
  'isVideo=true',
  'ignoreImg=true',
  'isMusic=true',
  'ignoreMusic=true',
  'ignoreM3U8',
  'isM3u8',
  'm3u8',  'isVideo',
  'ignoreVideo',
  'isMusic',
  'ignoreImg',
  'ignorePic',
  'noRule',
  'more',
  'cacheM3u8',
  'cacheM3u8WithHeaders',
  'onlyImg',
  'onlyText',
  'float',
  'full',
  'immersion',
  'noWeb',
  'webTheme',
  'webRule',
  'webPlay',
  'blockRules',
  'noSplashAd',
  'input',
  'confirm',
  'download',
  'lazy',
  'noLazy',
  'cache',
  'noCache',
  'noJump',
  'single',
  'hide',
  'showToolbar',
  'noTitle',
  'noToolBar',
  'noStatusBar',
  'noActionBar',
  'translucent',
  'fullScreen',
  'noLoadingImg',
  'group',
  'noGroup',
};

/// 链接尾旗标全集（官方 help_tag：isVideo 系、isMusic、ignore*、
/// lazy/parse/jx 形态旗标等；与运行页 PAGE_FLAG_RE 同表，文档对齐
/// 批 2026-12-06 补到原生路）：地址收口前必须剥掉，旗标本身只作
/// 语义判定（见 [haikuoHasFlag]），绝不原样交给播放器/图片层。
final RegExp haikuoPageFlagRe = RegExp(
  r'#(?:isVideo|ignoreVideo|isMusic|ignoreImg|ignorePic|isM3u8|m3u8|noLoading|noRefresh|noRecordHistory|noHistory|noRule|more|pre|cacheM3u8|cacheM3u8WithHeaders|onlyImg|onlyText|readTheme|float|fullTheme|full|immersion|noWeb|webTheme|webRule|webPlay|blockRules|noSplashAd|input|confirm|download|lazy|noLazy|cache|noCache|noJump|single|hide|showToolbar|noTitle|noToolBar|noStatusBar|noActionBar|translucent|fullScreen|noLoadingImg|group|noGroup)(?:=(?:true|false|[\w\-.]+))?#',
  caseSensitive: false,
);

/// 剥掉地址尾部（及串中）的海阔旗标，返回纯地址。
String haikuoStripFlags(String url) {
  var out = url.trim();
  if (!out.contains('#')) return out;
  out = out.replaceAll(haikuoPageFlagRe, '');
  // 文档另有「#扩展名#」式图片尾标（#.jpg# 类）：一并剥掉。
  out = out.replaceAll(
    RegExp(r'#\.(?:jpg|jpeg|png|gif|webp|bmp)#?', caseSensitive: false),
    '',
  );
  return out;
}

/// 地址是否带某旗标（name 不带 # 与 = 值，如 'isVideo'）。
bool haikuoHasFlag(String url, String name) {
  return RegExp(
    '#${RegExp.escape(name)}=(true|1)#',
    caseSensitive: false,
  ).hasMatch(url);
}

/// 把地址里的页面旗标（`#isVideo=true#`、`#immersiveTheme#` 等）剥掉。
///
/// 旗标只影响壳内渲染，不是地址的一部分；带着它们去取流会让播放器
/// 把 `#` 之后的签名参数当锚点丢掉。只认 [haikuoPageFlags] 里的名字，
/// 地址自身的哈希锚点保持原样。
({String url, Set<String> flags}) haikuoSplitPageFlags(String raw) {
  final flags = <String>{};
  var url = raw.trim();
  if (url.isEmpty || !url.contains('#')) return (url: url, flags: flags);
  final re = RegExp(r'#([A-Za-z][A-Za-z0-9_]*)(?:=([^#]*))?#');
  url = url.replaceAllMapped(re, (m) {
    final name = m.group(1) ?? '';
    final value = m.group(2);
    final key = value == null ? name : '$name=$value';
    if (!haikuoPageFlags.contains(key)) return m.group(0)!;
    flags.add(key);
    return '';
  });
  return (url: url.trim(), flags: flags);
}

/// 原版 lazy 归一表的「媒体对象」形 → 播放 JSON 形：含 `url`
/// 字符串（可再带 header/headers/names/subtitle）时整包交播放
/// 层，此前我方只认 `urls` 数组形、这种回包在取址判定里直接
/// 落空。不是媒体对象（无 url 或 url 空）回 null。audioUrls/
/// danmu 在 DramaPlaySource 里没有对应字段，与播放 JSON 形
/// 同限制、先不承接（载荷承接在运行页 play 桥那边）。
Map<String, dynamic>? haikuoNormalizePlayObject(Map<String, dynamic> map) {
  final url = '${map['url'] ?? ''}'.trim();
  if (url.isEmpty) return null;
  final headers = map['headers'] ?? map['header'];
  return {
    'urls': [url],
    'headers': ?headers,
    'names': ?map['names'],
    'subtitle': ?map['subtitle'],
  };
}

/// 播放 JSON（{urls:[...]} 形态）解析；不是该形态回 null。
Map<String, dynamic>? haikuoParsePlayJson(String text) {
  final t = text.trim();
  if (!t.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(t);
    if (decoded is! Map) return null;
    final map = {for (final e in decoded.entries) '${e.key}': e.value};
    final urls = map['urls'];
    if (urls is List && urls.isNotEmpty && '${urls.first}'.isNotEmpty) {
      return map;
    }
    // 媒体对象形（原版 lazy 归一表）：只有 url 一个键、或 url 再
    // 带 header/headers/names/subtitle 等键时，整包按播放对象
    // 承接（见 haikuoNormalizePlayObject）。
    return haikuoNormalizePlayObject(map);
  } catch (_) {
    return null;
  }
}

/// 是不是播放入口地址（lazy/直链/播放 JSON）——详情选集判定用，
/// 与一期 isPlayLinkUrl 同口径（x5/嗅探类不算，壳内解析不了）。
bool haikuoIsPlayEntry(String url) {
  final u = url.trim();
  if (u.isEmpty) return false;
  if (u.contains('@lazyRule=') || u.contains('hiker://lazy#')) return true;
  if (haikuoParsePlayJson(u) != null) return true;
  return haikuoIsMediaUrl(u);
}

/// 条目是不是「声明分类的导航项冒充卡片」：规则已在 class_name/
/// class_url 里声明过这个分类，find_rule 又把同名导航项混进
/// 列表输出（无 col_type、无封面、地址指向该分类的列表页）。
/// 分类已有自己的分类条，这一形态只许在那里出现；判定要求
/// 标题与声明分类同名、且地址里带该分类的 id 段（或就是声明
/// 的分类地址），不误伤有型卡片与同名真内容。
bool _haikuoIsDeclaredClassNav(
  String title,
  String url,
  List<DramaSiteCategory> classes,
) {
  if (classes.isEmpty || title.isEmpty) return false;
  var decoded = url;
  try {
    decoded = Uri.decodeComponent(url);
  } catch (_) {
    // 解不开就按原文比。
  }
  final tokens = decoded.split(RegExp(r'[^A-Za-z0-9]+')).toSet();
  for (final cls in classes) {
    if (cls.name.trim() != title) continue;
    final id = cls.id.trim();
    if (id.isEmpty) continue;
    if (id.startsWith('http')) {
      if (url == id || decoded.contains(id)) return true;
    } else if (tokens.contains(id) ||
        (id == title && decoded.contains(id))) {
      return true;
    }
  }
  return false;
}

/// 列表条目 → 壳卡片。纯 UI 行（标题行/分割/输入框等）与站内
/// 导航模板（hiker://empty 分段址）不进网格；@rule= 子页条目
/// 保留（点开走 detail 的子页脚本路）。已声明分类的同名导航项
/// （无型无封面、地址指向分类页）不进网格——分类串进视频列表
/// 的同病自查（2026-12-05）实证：这类条目混进来会被当成视频
/// 卡片，点开又解析不出详情。
List<DramaSiteItem> haikuoMapCatalogItems(
  List<dynamic> rawItems, {
  required bool fromSearch,
  List<DramaSiteCategory> declaredClasses = const [],
  String defaultColType = '',
}) {
  const cardCols = {
    '',
    'movie_3',
    'movie_3_marquee',
    'movie_2',
    'movie_1',
    'movie_1_left_pic',
    'movie_1_vertical_pic',
    'movie_1_vertical_pic_blur',
    'card_pic_1',
    'card_pic_2',
    'card_pic_2_2',
    'card_pic_2_2_left',
    'card_pic_3',
    'pic_1',
    'pic_1_full',
    'pic_1_center',
    'pic_2',
    'pic_2_card',
    'pic_3',
    'pic_3_square',
    'icon_4',
    'icon_4_card',
    'icon_small_4',
    'icon_small_3',
    'icon_round_4',
    'icon_round_small_4',
    'icon_2',
    'icon_2_round',
    'text_icon',
    'card',
    'film',
  };
  final items = <DramaSiteItem>[];
  final seen = <String>{};
  for (final raw in rawItems) {
    if (raw is! Map) continue;
    final rawCol = haikuoItemColType(raw);
    final col = rawCol.isEmpty ? defaultColType : rawCol;
    if (!cardCols.contains(col)) continue;
    final url = haikuoItemUrl(raw);
    if (url.isEmpty) continue;
    if (url.startsWith('hiker://empty') && !url.contains('@rule=')) continue;
    if (url.startsWith('toast://')) continue;
    final title = haikuoItemTitle(raw);
    final pic = haikuoItemPic(raw);
    if (title.isEmpty && pic.isEmpty) continue;
    if (rawCol.isEmpty &&
        pic.isEmpty &&
        !url.contains('@rule=') &&
        _haikuoIsDeclaredClassNav(title, url, declaredClasses)) {
      continue;
    }
    final id = '${fromSearch ? '\u0002' : ''}$url';
    if (!seen.add(id)) continue;
    items.add(
      DramaSiteItem(
        id: id,
        title: title.isEmpty ? '未命名' : title,
        cover: pic,
        remark: haikuoItemDesc(raw),
      ),
    );
  }
  return items;
}

/// 详情条目 → 壳详情（一期 renderDetail 的形态判定镜像）：
/// 头项给标题/海报，rich_text 给简介，text_1 与 playlist 分组
/// 给线路名，播放入口条目给选集，pic_1* 给剧照。
DramaSiteDetail haikuoMapDetailItems(
  List<dynamic> rawItems, {
  required String fallbackId,
  required String fallbackTitle,
  required String fallbackCover,
  String defaultColType = '',
}) {
  final maps = [
    for (final raw in rawItems)
      if (raw is Map) raw,
  ];
  Map? head;
  var headIndex = -1;
  if (maps.length > 1) {
    final first = maps.first;
    final rawCol = haikuoItemColType(first);
    final col = rawCol.isEmpty ? defaultColType : rawCol;
    if (haikuoItemPic(first).isNotEmpty &&
        !RegExp(r'^text_[2-9]$').hasMatch(col) &&
        col != 'text_center_1' &&
        col != 'rich_text') {
      head = first;
      headIndex = 0;
    }
  }

  final synopsisParts = <String>[];
  final stills = <String>[];
  final lines = <String>[];
  final episodes = <DramaSiteEpisode>[];
  final episodeLines = <String?>[];
  var currentLine = '';

  void noteLine(String name) {
    final cleaned = name
        .replaceFirst(RegExp(r'^播放线路\s*[：:]?\s*'), '')
        .replaceFirst(RegExp(r'^线路\s*[：:]?\s*'), '')
        .trim();
    if (cleaned.isEmpty) return;
    currentLine = cleaned;
    if (!lines.contains(cleaned)) lines.add(cleaned);
  }

  for (var i = 0; i < maps.length; i++) {
    if (i == headIndex) continue;
    final item = maps[i];
    final rawCol = haikuoItemColType(item);
    final col = rawCol.isEmpty ? defaultColType : rawCol;
    final url = haikuoItemUrl(item);
    final title = haikuoItemTitle(item);
    if (col == 'rich_text') {
      final body = _cleanText(
        '${item['title'] ?? item['desc'] ?? ''}',
      );
      if (body.isNotEmpty) synopsisParts.add(body);
      continue;
    }
    if (col == 'pic_1' || col == 'pic_1_full' || col == 'pic_1_center') {
      final pic = haikuoItemPic(item);
      if (pic.isNotEmpty && !stills.contains(pic)) stills.add(pic);
      continue;
    }
    // playlist 分组：extra.cls 含 playlist 的连续段是一条线路。
    final extra = item['extra'];
    final cls = extra is Map ? '${extra['cls'] ?? ''}' : '';
    if (RegExp(r'(^|\s)playlist(\s|$)').hasMatch(cls)) {
      noteLine(cls.replaceAll('playlist', '').trim());
    }
    final isEpisodeCol = RegExp(r'^text_(?:[2-9]|center_1)$').hasMatch(col);
    if (col == 'text_1' && !haikuoIsPlayEntry(url)) {
      noteLine(title);
      continue;
    }
    if ((isEpisodeCol || haikuoIsPlayEntry(url)) &&
        url.isNotEmpty &&
        !url.startsWith('hiker://empty')) {
      final epTitle = title.isEmpty ? '选集' : title;
      episodes.add(
        DramaSiteEpisode(videoId: url, title: epTitle, seriesId: fallbackId),
      );
      episodeLines.add(currentLine.isEmpty ? null : currentLine);
      continue;
    }
  }

  // 无选集时头项本身可播 → 头项作唯一一集（运行时海报播放键同口径）。
  if (episodes.isEmpty && head != null) {
    final headUrl = haikuoItemUrl(head);
    if (haikuoIsPlayEntry(headUrl)) {
      episodes.add(
        DramaSiteEpisode(
          videoId: headUrl,
          title: '正片',
          seriesId: fallbackId,
        ),
      );
      episodeLines.add(currentLine.isEmpty ? null : currentLine);
    }
  }

  // 多线路时集名拼「线路-集名」（与 TVBox 详情解析同口径，
  // 标准详情页按此前缀与 play_from 展示线路）。归属在收集期
  // 随 noteLine/playlist 时序维护（episodeLines 与 episodes 对齐）；
  // 单线路或归属未知时保持原名，避免误标。
  var namedEpisodes = episodes;
  if (lines.length > 1) {
    namedEpisodes = [
      for (var i = 0; i < episodes.length; i++)
        if (i < episodeLines.length && episodeLines[i] != null)
          DramaSiteEpisode(
            videoId: episodes[i].videoId,
            title: episodes[i].title.startsWith(episodeLines[i]!)
                ? episodes[i].title
                : '${episodeLines[i]}-${episodes[i].title}',
            seriesId: episodes[i].seriesId,
          )
        else
          episodes[i],
    ];
  }

  return DramaSiteDetail(
    id: fallbackId,
    title: head != null && haikuoItemTitle(head).isNotEmpty
        ? haikuoItemTitle(head)
        : fallbackTitle,
    cover: head != null && haikuoItemPic(head).isNotEmpty
        ? haikuoItemPic(head)
        : fallbackCover,
    synopsis: synopsisParts.isNotEmpty
        ? synopsisParts.join('\n')
        : (head != null ? haikuoItemDesc(head) : ''),
    extra: {
      if (lines.isNotEmpty) 'play_from': lines.join('\$\$\$'),
    },
    stills: stills,
    episodes: namedEpisodes,
  );
}

// ---------------------------------------------------------------------------
// 变量存储（getVar/putVar/storage0 的落盘点，按规则一份文件）
// ---------------------------------------------------------------------------

class HaikuoVarsStore {
  HaikuoVarsStore({this.file});

  final File? file;
  Map<String, dynamic> _cache = {};
  bool _loaded = false;

  Future<Map<String, dynamic>> read() async {
    if (_loaded) return Map.of(_cache);
    _loaded = true;
    final f = file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final decoded = jsonDecode(await f.readAsString());
          if (decoded is Map) {
            _cache = {for (final e in decoded.entries) '${e.key}': e.value};
          }
        }
      } catch (_) {
        // 变量文件损坏不拦规则：当空表用。
        _cache = {};
      }
    }
    return Map.of(_cache);
  }

  Future<void> write(Map<String, dynamic> vars) async {
    _cache = Map.of(vars);
    _loaded = true;
    final f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(_cache));
    } catch (_) {
      // 写不进只丢本次持久化，不拦规则。
    }
  }
}

// ---------------------------------------------------------------------------
// 客户端
// ---------------------------------------------------------------------------

/// 首页信封缓存条目：信封本体 + 从它收割出的分类表。
class _HaikuoHomeCacheEntry {
  const _HaikuoHomeCacheEntry(this.envelope, this.categories);

  final Map<String, dynamic> envelope;
  final List<DramaSiteCategory> categories;
}

class HaikuoSiteContentClient extends DramaSiteContentClient {
  HaikuoSiteContentClient({
    required this.program,
    required this.rule,
    HaikuoEvalFn? evalFn,
    HaikuoVarsStore? varsStore,
    String? cryptoFactorySource,
    this._filesRoot,
    this._xpagesResolver,
  }) : _evalFn = evalFn ?? _defaultHaikuoEval,
       _varsStore = varsStore ?? HaikuoVarsStore(),
       _cryptoFactorySource = cryptoFactorySource ?? haikuoCryptoFactorySource();

  final HaikuoProgram program;
  final HaikuoRuleData rule;
  final HaikuoEvalFn _evalFn;
  final HaikuoVarsStore _varsStore;
  final String _cryptoFactorySource;
  final HaikuoXPagesResolver? _xpagesResolver;

  /// 跨规则子页注入表（G1b）的本实例缓存：脚本里的 ?rule=
  /// 引用在构造期不变，扫一遍查一遍即可。
  Future<Map<String, Map<String, String>>>? _xpagesFuture;

  /// startProxyServer 登记表（G7，静态跨实例、按 program 分）：
  /// 规则在目录/详情求值里登记的服务代码随信封回来登记在这，
  /// 点播命中 `hiker://proxy/<id>` 时按 program＋id 取码重放。
  /// 与详情缓存同为进程内状态：登记发生在打开站点的求值里，
  /// 点播在同一进程生命周期内，跨实例查得到。
  static final Map<String, Map<String, String>> _proxyServersByProgram = {};

  /// 播放解析按次动态解（G11）：海阔官方口径是点播时按当前
  /// 集当场解，本客户端的 playSource 本就如此；此覆写让上层
  /// 不得把结果放进跨集缓存、不得预取下一集（见基类注）。
  @override
  bool get dynamicPlayResolution => true;

  /// saveFile 家族的落盘根（海阔存储根，与运行页 HaikuoSavedFiles
  /// 同一个落点）；为空时只走本实例内存表（测试/无存储环境），
  /// 同一客户端内的存→播链照样成立，跨实例不持久。
  final Directory? _filesRoot;

  /// 本实例已收走的 saveFile 内容（键→字节）：信封文件操作的第
  /// 一落点，取址判定先查它、再查落盘（落盘是异步的，同一轮取址
  /// 链里刚存的文件必须立即可见）。
  final Map<String, Uint8List> _savedFileMemory = {};

  /// 详情缓存：同一客户端实例内 detail 只跑一次（详情页的目录与
  /// 简介加载器共用，与 openDramaSiteItem 的缓存口径一致）。
  final Map<String, DramaSiteDetail> _detailCache = {};

  /// 模块内分类的收割缓存(顶层未声明分类时才用,见 categories)。
  List<DramaSiteCategory>? _harvestedCategories;

  /// 页码变量名（程序级静态）：从 nav lazy 的字面量复位与翻页
  /// lazy 的实参里学到的规则页码状态变量名。页码所有权归壳
  /// （地址 fypage 占位＋MY_PAGE 逐次注入是正路），变量桥是把
  /// 壳的页码送达「只读自家页码变量」规则的回灌通道（C2）。
  static final Map<String, Set<String>> _pageVarsByProgram = {};

  /// 同页守卫状态：上一轮 catalog 的（分类＋筛选）键与条目
  /// id 序——翻页后与上一页逐字相同说明页码没送达规则，关掉
  /// hasMore 防无限同页预取（C2）。
  String _lastCatalogKey = '';
  List<String> _lastCatalogIds = const [];

  Set<String> get _pageVars =>
      _pageVarsByProgram.putIfAbsent(program.id, () => {});

  /// 首页信封跨实例缓存（分类解析提速，文档对齐批补）：客户端
  /// 每次打开都新建，实例级收割缓存活不过一次打开——同一规则、
  /// 同一份变量状态下，首页脚本（cls 空、第一页、无筛选）只跑
  /// 一次，categories 与首屏 catalog 共用同一份信封。键含规则
  /// 原文指纹与变量指纹：规则更新或变量变了就自动失效。
  static final Map<String, _HaikuoHomeCacheEntry> _homeEnvelopeCache = {};

  /// fyIndex 定位表：目录/搜索映射时按 (programId, 条目地址) 记
  /// 下标，详情脚本里的 fyIndex 占位符按它替换（官方文档：fyIndex
  /// 是「当前详情在上级列表中的序号」）。静态跨实例，查不到回 0。
  static final Map<String, int> _haikuoItemIndexes = {};

  /// 「点一下换分类」型分类钮(地址里没有分类 id,动作全靠 lazyRule):
  /// 分类 id -> 那次点击要跑的代码。选分类时原样重放一遍。
  final Map<String, ({String code, String base})> _navTaps = {};
  int _navTapSeq = 0;

  String _homeCacheKey(Map<String, dynamic> vars) {
    final keys = vars.keys.toList()..sort();
    final fingerprint = jsonEncode({
      for (final k in keys) k: vars[k],
    });
    // 尾段是变量仓身份：工厂客户端按 programId 共享同一变量仓，
    // 跨实例复用成立；自带变量仓的客户端（测试/直构）互不串扰，
    // 不会吃到别人变量状态下产出的信封。
    return '${program.id}|${program.rawJson.hashCode}|$fingerprint'
        '|${identityHashCode(_varsStore)}';
  }

  List<DramaSiteCategory> _harvestCats(Map<String, dynamic> envelope) {
    final cats = <DramaSiteCategory>[];
    final seen = <String>{};
    final literalWrites = <String, Set<String>>{};
    for (final raw in _itemsOf(envelope)) {
      if (raw is! Map) continue;
      final cat = _navCategoryOf(raw);
      if (cat != null && seen.add(cat.id)) cats.add(cat);
      // C2 页码变量学习：每条 lazy 导航的字面量写表先攒起来
      // （翻页钮不在收割循环里——收割只跑首页信封；且字面量
      // 写表里翻页 lazy 的动态 putMyVar 不落字面量，不污染）。
      final url = haikuoItemUrl(raw);
      if (!url.contains('@rule=')) {
        final tap = _lazyTapOf(url);
        if (tap != null &&
            !_navCardCols.contains(haikuoItemColType(raw).trim())) {
          for (final e in haikuoLazyLiteralWrites(tap.code).entries) {
            literalWrites
                .putIfAbsent(e.key, () => <String>{})
                .addAll(e.value);
          }
        }
      }
    }
    // 页码变量学习：每个 nav lazy 都以字面量 '1' 复位的变量，
    // 就是规则的页码状态——切分类即回到第一页是它的语义本身。
    // 分类变量靠入参写、不走字面量，天然不在此列。
    for (final e in literalWrites.entries) {
      if (e.value.length == 1 && e.value.single == '1') {
        _pageVars.add(e.key);
      }
    }
    return cats;
  }

  /// 从一轮输出的翻页 lazy 里学页码变量名（实参「变量名|页」）。
  void _learnPagerVars(Map<String, dynamic> envelope) {
    if (rule.classes.isNotEmpty) return;
    for (final raw in _itemsOf(envelope)) {
      if (raw is! Map) continue;
      final code = haikuoLazyCodeOf(haikuoItemUrl(raw));
      if (code == null) continue;
      for (final m in haikuoPagerArgRe.allMatches(code)) {
        _pageVars.add(m.group(1)!);
      }
    }
  }

  /// 页码回灌（C2）：把壳的当前页写进规则的页码变量。只在无
  /// 声明分类的收割 regime 下启用——声明分类走分段/MY_PAGE
  /// 回灌，两路不叠加；变量驱动型规则只读自家页码变量，正路注入
  /// 送不到，必须经这道桥把壳的页码显式回灌进求值上下文。
  Future<void> _feedPageVars(int page) async {
    if (rule.classes.isNotEmpty || rule.isHghubx) return;
    final names = _pageVars;
    if (names.isEmpty) return;
    final current = await _varsStore.read();
    var changed = false;
    final next = Map<String, dynamic>.of(current);
    for (final name in names) {
      if ('${next[name] ?? ''}' != '$page') {
        next[name] = '$page';
        changed = true;
      }
    }
    if (changed) await _varsStore.write(next);
  }

  void _rememberItemIndexes(List<DramaSiteItem> items) {
    for (var i = 0; i < items.length; i++) {
      _haikuoItemIndexes['${program.id}\n${items[i].id}'] = i;
    }
  }

  String _applyFyIndex(String script, String seriesId) {
    if (!script.contains('fyIndex')) return script;
    final index = _haikuoItemIndexes['${program.id}\n$seriesId'] ?? 0;
    return script.replaceAll('fyIndex', '$index');
  }

  /// 落盘文件注入快照（文件批）：小文件带内容、大文件只有名字。
  /// 内容上限单件 256KB、总量 1MB——cookie/令牌/本地化清单都在
  /// 这个量级；真有大件只登记名字（fileExist 准、readFile 回空，
  /// 与运行页读不到文件时同口径）。内存表里的新存优先于落盘。
  Future<({Map<String, String> contents, List<String> names})>
  _savedFilesSeed() async {
    final contents = <String, String>{
      for (final e in _savedFileMemory.entries)
        e.key: utf8.decode(e.value, allowMalformed: true),
    };
    final names = <String>{..._savedFileMemory.keys};
    final root = _filesRoot;
    if (root != null) {
      var total = contents.values.fold(0, (sum, s) => sum + s.length);
      for (final name in await HaikuoSavedFiles.listSavedFileNames(root)) {
        if (!names.add(name)) continue;
        if (total >= 1024 * 1024) continue;
        final bytes = await HaikuoSavedFiles.readSavedFile(root, name);
        if (bytes == null || bytes.length > 256 * 1024) continue;
        total += bytes.length;
        contents[name] = utf8.decode(bytes, allowMalformed: true);
      }
    }
    return (contents: contents, names: names.toList()..sort());
  }

  /// saveFile 相对路径键校验（承接面补齐批）：垫片规范化后的键
  /// 保留子路径（cache/xx.m3u8、rules/xx.txt、data/xx），信封来自
  /// 求值、落盘前再防一手——段非空、无 '.'/'..'、无反斜杠。
  static bool _isSavedFileKey(String name) {
    if (name.isEmpty || name.contains('\\')) return false;
    for (final seg in name.split('/')) {
      if (seg.isEmpty || seg == '.' || seg == '..') return false;
    }
    return true;
  }

  /// 收走信封里的文件操作（saveFile/deleteFile 的 Dart 侧落点）：
  /// 先记本实例内存表（同一轮取址链立即可见），再落盘到与运行页
  /// 共用的 saved_files（跨求值/跨实例靠它＋注入快照接续）。
  /// 内存键保留子路径（与垫片规范化键一致）；落盘层
  /// HaikuoSavedFiles 内部仍按 basename 找文件，两路各自自洽。
  Future<void> _applyEnvelopeFiles(Map<String, dynamic> envelope) async {
    final ops = envelope['files'];
    if (ops is! List) return;
    for (final op in ops) {
      if (op is! Map) continue;
      final name = '${op['name'] ?? ''}';
      if (!_isSavedFileKey(name)) continue;
      final root = _filesRoot;
      if (op['op'] == 'delete') {
        _savedFileMemory.remove(name);
        if (root != null) await HaikuoSavedFiles.deleteSavedFile(root, name);
      } else {
        final bytes = Uint8List.fromList(utf8.encode('${op['content'] ?? ''}'));
        _savedFileMemory[name] = bytes;
        if (root != null) {
          await HaikuoSavedFiles.writeSavedFile(root, name, bytes);
        }
      }
    }
  }

  /// 按名读 saveFile 文件：内存表优先（全路径键→basename 键两级，
  /// 兼容跨形态引用），落盘兜底（命中回填内存）。
  Future<Uint8List?> _readSavedFile(String name) async {
    var hit = _savedFileMemory[name];
    if (hit == null && name.contains('/')) {
      hit = _savedFileMemory[name.split('/').last];
    }
    if (hit != null) return hit;
    final root = _filesRoot;
    if (root == null) return null;
    final bytes = await HaikuoSavedFiles.readSavedFile(root, name);
    if (bytes != null) _savedFileMemory[name] = bytes;
    return bytes;
  }

  /// 把 saveFile 文件经本地媒体代理出给播放器：与运行页 /__files/
  /// 同口径（本地 http 地址、尾巴带文件名，播放器凭后缀认流
  /// 类型）。本地代理被用户关掉时 registerHandler 抛中文
  /// StateError，原样往上抛、不静默假播。
  Future<String> _serveSavedFile(String name, Uint8List bytes) async {
    final base = await LocalMediaProxy.instance.registerHandler(
      handler: (uri) async => LocalProxyResponse(
        status: 200,
        mime: haikuoSavedFileMime(name),
        body: bytes,
      ),
    );
    // 地址尾巴只带 basename：子路径键（cache/xx.m3u8）的斜杠不进
    // URL，播放器凭尾巴后缀判类型、代理按 handler 出字节。
    return '$base/${Uri.encodeComponent(name.split('/').last)}';
  }

  Future<Map<String, dynamic>> _runScript({
    required String script,
    required String myUrl,
    required int page,
    required String cls,
    String keyword = '',
    String lazyCode = '',
    String lazyInput = '',
    String area = '',
    String year = '',
    String sort = '',
    String type = '',
    Map<String, dynamic> params = const {},
    int timeoutMs = 30000,
  }) async {
    final vars = await _varsStore.read();
    final seed = await _savedFilesSeed();
    final assembled = buildHaikuoEvalScript(
      cryptoFactorySource: _cryptoFactorySource,
      vars: vars,
      myUrl: myUrl,
      page: page,
      cls: cls,
      keyword: keyword,
      rule: rule.raw,
      ua: rule.ua,
      preRule: rule.preRule,
      mainScript: script,
      lazyCode: lazyCode,
      lazyInput: lazyInput,
      pages: rule.pages,
      // 无 resolver（测试直构/未接库）时同步给空表，不为没配
      // 的功能给每条请求链加一跳异步等待。
      xpages: _xpagesResolver == null ? const {} : await _xpages(),
      area: area,
      year: year,
      sort: sort,
      type: type,
      params: params,
      savedFiles: seed.contents,
      savedFileNames: seed.names,
    );
    dynamic result;
    try {
      result = await _evalFn(assembled, timeoutMs: timeoutMs);
    } catch (e) {
      debugPrint('海阔规则执行失败（${program.name}）：$e');
      // 云盾是站点侧的限制，不是壳缺能力、也不是规则写错：原样给中文
      // 原因，别让用户拿「规则执行失败」去反复改一条本来对的规则。
      if ('$e'.contains('Cloudflare')) {
        throw StateError('这个站被 Cloudflare 盾挡住了（不是规则本身的问题），需要过盾中转才能取到内容');
      }
      // 放宽口径：缺哪项宿主能力就中文点名，不给一句没头没尾的
      // 「执行失败」——用户/日志能直接看出是壳缺能力还是规则
      // 本身的问题。认不出具体能力的仍走通用说法。
      final missing = RegExp(
        r'(\$?\w+) is not defined|(\$?\w+) is not a function',
      ).firstMatch('$e');
      if (missing != null) {
        final name = missing.group(1) ?? missing.group(2) ?? '';
        if (name.isNotEmpty) {
          throw StateError('规则执行失败：壳内暂未提供「$name」，这条规则的这一面先用不了');
        }
      }
      throw StateError('规则执行失败，请稍后重试');
    }
    if (result is! Map) {
      throw StateError('规则没有返回数据');
    }
    final envelope = {for (final e in result.entries) '${e.key}': e.value};
    if (envelope['__hkEnvelope'] != 1) {
      throw StateError('规则没有返回数据');
    }
    final newVars = envelope['vars'];
    if (newVars is Map) {
      await _varsStore.write({
        for (final e in newVars.entries) '${e.key}': e.value,
      });
    }
    // saveFile/deleteFile 的信封回传（文件批补）：落盘＋记内存表，
    // 后续求值靠注入快照读回、取址判定靠 hiker://files/ 解析。
    await _applyEnvelopeFiles(envelope);
    // startProxyServer 的信封回传（适配批 G7）：登记进静态表，
    // 点播命中 hiker://proxy/ 时取码重放。
    _applyEnvelopeProxies(envelope);
    // setError/toast 的信封回传（文档对齐批补）：规则主动报错且
    // 没有产出任何条目/lazy 时，把规则的话当失败原因抛出，不再
    // 吞成「没有数据」；toast 只记日志（壳内无全局 toast 通道）。
    final toasts = envelope['toasts'];
    if (toasts is List) {
      for (final t in toasts) {
        debugPrint('海阔规则提示（${program.name}）：$t');
      }
    }
    final errorText = '${envelope['error'] ?? ''}'.trim();
    if (errorText.isNotEmpty &&
        _itemsOf(envelope).isEmpty &&
        envelope['lazy'] == null) {
      throw StateError(errorText);
    }
    return envelope;
  }

  List<dynamic> _itemsOf(Map<String, dynamic> envelope) {
    final items = envelope['items'];
    if (items is List) return items;
    if (items is Map) return [items];
    return const [];
  }

  /// 跨规则子页注入表（G1b）：扫本规则全部脚本字段里的
  /// ?rule=<他规则> 引用，逐个按名向 resolver 查 pages。
  /// 没有 resolver（测试直构）或脚本无跨规则引用时回空表。
  Future<Map<String, Map<String, String>>> _xpages() {
    final resolver = _xpagesResolver;
    if (resolver == null) return Future.value(const {});
    return _xpagesFuture ??= _collectXPages(resolver);
  }

  Future<Map<String, Map<String, String>>> _collectXPages(
    HaikuoXPagesResolver resolver,
  ) async {
    final titles = <String>{};
    final refRe = RegExp("[?&]rule=([^&'\"\\s]+)");
    void scan(String? script) {
      if (script == null || script.isEmpty) return;
      for (final m in refRe.allMatches(script)) {
        var title = m.group(1)!;
        try {
          title = Uri.decodeComponent(title);
        } catch (_) {}
        if (title.isNotEmpty && title != rule.title) titles.add(title);
      }
    }

    scan(rule.findRule);
    scan(rule.searchFind);
    scan(rule.detailFindRule);
    scan(rule.sdetailFindRule);
    scan(rule.preRule);
    scan(rule.searchUrl);
    for (final code in rule.pages.values) {
      scan(code);
    }
    final out = <String, Map<String, String>>{};
    for (final title in titles) {
      try {
        final pages = await resolver(title);
        if (pages.isNotEmpty) out[title] = pages;
      } catch (_) {
        // 查不到的目标规则：不注入，prelude 命中引用时回中文
        // 错误，比整面崩好。
      }
    }
    return out;
  }

  /// 收走信封里的 startProxyServer 登记（G7）：登记表按
  /// program 静态存，点播解析 hiker://proxy/ 时取用。
  void _applyEnvelopeProxies(Map<String, dynamic> envelope) {
    final proxies = envelope['proxies'];
    if (proxies is! Map || proxies.isEmpty) return;
    final table = _proxyServersByProgram.putIfAbsent(
      program.id,
      () => <String, String>{},
    );
    for (final e in proxies.entries) {
      table['${e.key}'] = '${e.value}';
    }
  }

  @override
  Future<List<DramaSiteCategory>> categories() async {
    // 只有一颗「全部」的声明等于没声明分类：杏色吧这类规则把分类放在
    // 子页模块的首页输出里，class_name 只留「全部」占位。以前这里
    // 见到非空就直接返回，影视区分类条于是只剩一颗「全部」——真实
    // 分类永远出不来。有真实分类才直接返回；只有占位的先照模块内
    // 分类去收，收不到再退回声明值（行为与改前一致）。
    final declared = rule.classes;
    final hasRealDeclared = declared.any(
      (c) => c.id != 'all' && c.displayName.trim() != '全部',
    );
    if (hasRealDeclared) return declared;
    if (rule.isHghubx || rule.isLinkForm) {
      return declared.isNotEmpty ? declared : const [DramaSiteCategory('all', '全部')];
    }
    final harvested = _harvestedCategories;
    if (harvested != null) return harvested;
    // 模块内分类（杏色吧型，顶层 class_name 为空、分类全在子页
    // 模块的首页输出里）：跑一次首页脚本，把输出中的导航条目
    // （分类按钮）收成壳分类——分类归分类条、卡片归列表，
    // 两边永不相加（防 DS 式摊平：66＝30 分类＋36 卡片）。
    var result = const [DramaSiteCategory('all', '全部')];
    try {
      final vars = await _varsStore.read();
      final cacheKey = _homeCacheKey(vars);
      final cached = _homeEnvelopeCache[cacheKey];
      if (cached != null) {
        result = cached.categories.isNotEmpty
            ? cached.categories
            : const [DramaSiteCategory('all', '全部')];
        _harvestedCategories = result;
        return result;
      }
      final myUrl = haikuoCatalogUrl(rule, '', 1, vars: vars);
      final Map<String, dynamic> envelope;
      if (rule.isPagesForm) {
        envelope = await _runScript(
          script: _entryScript('home'),
          myUrl: myUrl,
          page: 1,
          cls: '',
          type: 'home',
        );
      } else if (rule.findRuleIsSelector) {
        envelope = await _runScript(
          script:
              '__hkRunDeclarative(${jsonEncode(rule.findRule)}, "catalog")',
          myUrl: myUrl,
          page: 1,
          cls: '',
          type: 'home',
        );
      } else {
        envelope = await _runScript(
          script: rule.findRule,
          myUrl: myUrl,
          page: 1,
          cls: '',
          type: 'home',
        );
      }
      final cats = _harvestCats(envelope);
      _homeEnvelopeCache[cacheKey] = _HaikuoHomeCacheEntry(envelope, cats);
      if (cats.isNotEmpty) result = cats;
    } catch (_) {
      // 首页脚本跑不通时不拦站：分类面退声明值（没有就「全部」），
      // 列表面照常。
      result = declared.isNotEmpty
          ? declared
          : const [DramaSiteCategory('all', '全部')];
    }
    _harvestedCategories = result;
    return result;
  }

  /// 首页输出里的导航条目 → 壳分类：只认带分段分类地址
  /// （hiker://empty##<分类id>##…）的条目；有型的只认导航型
  /// （scroll_button 等），@rule= 详情入口不算分类。
  DramaSiteCategory? _navCategoryOf(Map item) {
    final url = haikuoItemUrl(item);
    if (url.contains('@rule=')) return null;
    // `$('#...').lazyRule(fn, arg)` 型的分类钮:地址里没有分类 id,
    // 换分类全靠点一下跑函数(putMyVar 改分类 + 刷新)。Jable 这类
    // 小程序的一级分类全是这个形态,以前整条被判成「不是分类入口」,
    // 分类条就只剩一颗「全部」。这里把那次点击的动作存下来,
    // 选分类时原样重放。
    final tap = _lazyTapOf(url);
    if (tap != null) {
      if (_navCardCols.contains(haikuoItemColType(item).trim())) return null;
      final tapName = haikuoItemTitle(item)
          .replaceFirst(RegExp(r'^[\u2713\u2714\u221A]\s*'), '')
          .trim();
      if (tapName.isEmpty) return null;
      final tapId = 'hknav:${_navTapSeq++}';
      _navTaps[tapId] = tap;
      return DramaSiteCategory(tapId, tapName);
    }
    String? cls;
    if (url.startsWith('hiker://empty##')) {
      // hiker://empty##<分类id> / ##<分类id>##<分页>
      final segs = url.split('##');
      if (segs.length < 2) return null;
      cls = segs[1].trim();
    } else if (url.contains('?')) {
      // 链接型的分类入口：hiker://page/xx?cls=yy、hiker://empty?class=yy
      // （规则里写 tid/type/category 的也认）。以前只认 ## 形态，
      // 这类规则的真实分类全被漏掉，分类条只剩一颗「全部」。
      final query = url.substring(url.indexOf('?') + 1);
      for (final pair in query.split('&')) {
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final key = pair.substring(0, eq).trim().toLowerCase();
        if (const {'cls', 'class', 'category', 'type', 'tid'}.contains(key)) {
          cls = pair.substring(eq + 1).trim();
          break;
        }
      }
    }
    if (cls == null) return null;
    cls = Uri.decodeComponent(cls).trim();
    if (cls.isEmpty || cls == 'fypage' || cls == 'fyclass' || cls == 'all') {
      return null;
    }
    final col = haikuoItemColType(item).trim();
    if (_navCardCols.contains(col)) return null;
    final name = haikuoItemTitle(item);
    if (name.isEmpty) return null;
    return DramaSiteCategory(cls, name);
  }

  /// 卡片型列不可能是分类入口(那些是内容格子):黑名单比白名单稳,
  /// 规则里分类按钮的型五花八门(button/text/grid/自定义名),
  /// 白名单会把它们全挡掉。
  static const Set<String> _navCardCols = {
    'movie_1',
    'movie_2',
    'movie_3',
    'movie_4',
    'list',
    'video_1',
    'video_2',
    'pic_1',
    'pic_2',
    'pic_3',
    'grid_1',
    'grid_2',
    'grid_3',
    'long_text',
  };

  /// 从 `<flags>@lazyRule=.js:(function(s){...})("0")` 里取出可重放的代码。
  /// 前缀旗标(`#noLoading####noRecordHistory#`)原样留作 input。
  ({String code, String base})? _lazyTapOf(String url) {
    final idx = url.indexOf('@lazyRule=');
    if (idx <= 0) return null;
    final base = url.substring(0, idx).trim();
    var code = url.substring(idx + '@lazyRule='.length).trim();
    if (code.startsWith('.js:')) code = code.substring(4).trim();
    if (code.startsWith('js:')) code = code.substring(3).trim();
    if (code.isEmpty) return null;
    return (code: code, base: base);
  }

  /// 筛选组（与 XBPQ 客户端同签名，壳网格共用一套筛选行）：
  /// 规则声明了地区/年份/排序哪件就出哪件，壳里跟着规则变；
  /// 每组首项是壳筛选行惯例的「全部」（空值）。
  List<XbpqFilterGroup> filterGroups(String categoryId) {
    List<XbpqFilterOption> withAll(List<XbpqFilterOption> options) => [
      const XbpqFilterOption('全部', ''),
      ...options,
    ];
    return [
      if (rule.areas.isNotEmpty) XbpqFilterGroup('area', withAll(rule.areas)),
      if (rule.years.isNotEmpty) XbpqFilterGroup('year', withAll(rule.years)),
      if (rule.sorts.isNotEmpty) XbpqFilterGroup('sort', withAll(rule.sorts)),
    ];
  }

  /// find_rule 是模块入口形态（`$.require("模块").home()`）时，
  /// 把入口方法换成 search 的脚本；不是这形态回 null。海阔小
  /// 程序模块的各面同表（home/search/detail…），搜索面就挂在
  /// 同一个模块上（C3）。
  String? _moduleSearchScript() {
    final src = stripHaikuoJsPrefix(rule.findRule);
    final m = RegExp(
      r'''\$\.require\(\s*['"][^'"]+['"]\s*\)\s*\.\s*home\s*\(''',
    ).firstMatch(src);
    if (m == null) return null;
    final head = m.group(0)!;
    final swapped = head.replaceAll(RegExp(r'\.\s*home\s*\($'), '.search(');
    return src.substring(0, m.start) + swapped + src.substring(m.end);
  }

  /// pages 小程序型的入口页脚本：入口页是模块（写了 $.exports）
  /// 时经 $.require 取对应面方法跑；是纯脚本页时整页直跑。
  String _entryScript(String method) {
    final path = rule.entryPagePath;
    final code = rule.pages[path] ?? '';
    if (code.contains(r'$.exports')) {
      return '(function(){ var m = \$.require(${jsonEncode(path)}); '
          'if (m && typeof m.$method === "function") { m.$method(); } '
          'else { setResult([]); } })()';
    }
    return code;
  }

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) =>
      catalogFiltered(categoryId, page, const {});

  /// 重放一次分类钮点击:跑它的 lazyRule(改 myVar + 刷新),跑完
  /// 变量由 _runScript 写回,后续列表请求就按新分类取。
  /// 翻页时顺手把规则里「页码」形态的变量推到目标页——这类规则
  /// 的分页也是读自己的 myVar,不推的话永远停在第 1 页。
  Future<void> _runCategoryTap(
    ({String code, String base}) tap,
    int page,
  ) async {
    try {
      await _runScript(
        script: '',
        myUrl: tap.base,
        page: page,
        cls: '',
        lazyCode: tap.code,
        lazyInput: tap.base,
        timeoutMs: 20000,
      );
      if (page > 1) {
        final vars = await _varsStore.read();
        var touched = false;
        for (final key in vars.keys.toList()) {
          if (RegExp(r'(^|_)page$').hasMatch(key)) {
            vars[key] = '$page';
            touched = true;
          }
        }
        if (touched) await _varsStore.write(vars);
      }
    } catch (e) {
      debugPrint('海阔分类钮执行失败(${program.name}):$e');
    }
  }

  /// 带筛选的列表：每次选择都把筛选值回灌进规则请求——分段序
  /// MY_URL（##分类##页##排序##地区##年份）、fyarea/fyyear/
  /// fysort 全局与模板代入三路同源（haikuoCatalogUrl＋组装脚本）。
  Future<DramaSiteCatalogPage> catalogFiltered(
    String categoryId,
    int page,
    Map<String, String> filters,
  ) async {
    if (rule.isHghubx) {
      return const DramaSiteCatalogPage(items: [], hasMore: false);
    }
    // 分类钮型分类:没有能拼的地址,先把那次点击跑一遍(规则里是
    // 改 myVar 换分类 + 刷新,刷新在壳里是空实现),再按新的变量
    // 跑列表。这是 Jable 这类小程序唯一的换分类方式。
    final navTap = _navTaps[categoryId];
    if (navTap != null) await _runCategoryTap(navTap, page);
    final cls = categoryId == 'all' || navTap != null ? '' : categoryId;
    final area = filters['area'] ?? '';
    final year = filters['year'] ?? '';
    var sort = filters['sort'] ?? '';
    // 运行时口径：排序有声明时缺省取第一个值。
    if (sort.isEmpty && rule.sorts.isNotEmpty) {
      sort = rule.sorts.first.value;
    }
    final vars = await _varsStore.read();
    final myUrl = haikuoCatalogUrl(
      rule,
      cls,
      page,
      vars: vars,
      area: area,
      year: year,
      sort: sort,
    );
    // 首屏可复用首页信封：分类钮（navTap）先跑过 lazy 副作用才
    // 能复用——它改了变量，键已含新变量状态；但为与合并树同口径
    // （lazy 分类不复用），这里仍排除 navTap。
    final reusableHome = cls.isEmpty &&
        page == 1 &&
        area.isEmpty &&
        year.isEmpty &&
        sort.isEmpty &&
        !rule.isLinkForm &&
        navTap == null;
    final cacheKey = _homeCacheKey(vars);
    final cachedHome = reusableHome
        ? _homeEnvelopeCache[cacheKey]?.envelope
        : null;
    if (cachedHome == null) {
      // C2 回灌：页码归壳——MY_PAGE/fypage 是组装脚本每次注入
      // 的正路；变量驱动型规则只读自家页码变量，再经变量桥把
      // 壳的当前页写进它的页码状态（见 _feedPageVars）。必须在
      // _runCategoryTap（tap 把页码变量复位回 '1'）之后、列表
      // 求值之前，顺序不能反。调用点先按 _feedPageVars 自身
      // 的三道早退（声明分类 / HGhubX / 未学到变量名）过滤：
      // 早退时不发一次空 await——空 await 会多占一个微任务，
      // 把列表求值推出当前泵（网格的筛选断言按泵内脚本序取
      // last，晚一拍就撞上随后发出的第 2 页预取）。
      if (rule.classes.isEmpty &&
          !rule.isHghubx &&
          _pageVars.isNotEmpty) {
        await _feedPageVars(page);
      }
    }
    final Map<String, dynamic> envelope;
    if (cachedHome != null) {
      envelope = cachedHome;
    } else if (rule.isLinkForm) {
      envelope = await _runScript(
        script: '__hkRunLinkPage(${jsonEncode(rule.url)})',
        myUrl: rule.url,
        page: page,
        cls: cls,
        area: area,
        year: year,
        sort: sort,
        type: 'home',
      );
    } else if (rule.isPagesForm) {
      envelope = await _runScript(
        script: _entryScript('home'),
        myUrl: myUrl,
        page: page,
        cls: cls,
        area: area,
        year: year,
        sort: sort,
        type: 'home',
      );
    } else if (rule.findRuleIsSelector) {
      envelope = await _runScript(
        script:
            '__hkRunDeclarative(${jsonEncode(rule.findRule)}, "catalog")',
        myUrl: myUrl,
        page: page,
        cls: cls,
        area: area,
        year: year,
        sort: sort,
        type: 'home',
      );
    } else {
      envelope = await _runScript(
        script: rule.findRule,
        myUrl: myUrl,
        page: page,
        cls: cls,
        area: area,
        year: year,
        sort: sort,
        type: 'home',
      );
    }
    if (reusableHome && cachedHome == null) {
      _homeEnvelopeCache[cacheKey] = _HaikuoHomeCacheEntry(
        envelope,
        _harvestCats(envelope),
      );
    }
    final items = haikuoMapCatalogItems(
      _itemsOf(envelope),
      fromSearch: false,
      declaredClasses: rule.classes,
      defaultColType: rule.colType,
    );
    _rememberItemIndexes(items);
    _learnPagerVars(envelope);
    // hasMore 收口（C2）：信封里带了 pager 总页数（「共 N 页」
    // 文本条是渲染层的总页数出口）就按总页数判；有「下一页」
    // lazy 钮算还有下一页；都没有才回落「本页非空」启发式。
    // 同页守卫：翻页后条目与上一页逐字相同（页码没送达规则）
    // 一律关掉——否则网格会无限预取同一页、白烧求值预算。
    int? totalPages;
    var hasNextLazy = false;
    for (final raw in _itemsOf(envelope)) {
      if (raw is! Map) continue;
      final title = haikuoItemTitle(raw);
      final m = RegExp(r'共\s*(\d+)\s*[页頁]').firstMatch(title);
      if (m != null) totalPages = int.tryParse(m.group(1)!);
      if (!hasNextLazy &&
          (title.contains('下一页') || title.contains('下一頁')) &&
          haikuoLazyCodeOf(haikuoItemUrl(raw)) != null) {
        hasNextLazy = true;
      }
    }
    var hasMore = totalPages != null
        ? page < totalPages
        : (hasNextLazy || items.isNotEmpty);
    final sig = [for (final e in items) e.id];
    final catalogKey = '$categoryId|$area|$year|$sort';
    if (page > 1 &&
        catalogKey == _lastCatalogKey &&
        sig.isNotEmpty &&
        sig.length == _lastCatalogIds.length &&
        sig.asMap().entries.every((e) => e.value == _lastCatalogIds[e.key])) {
      hasMore = false;
    }
    _lastCatalogKey = catalogKey;
    _lastCatalogIds = sig;
    return DramaSiteCatalogPage(items: items, hasMore: hasMore);
  }

  @override
  Future<List<DramaSiteItem>> search(String query) async {

    if (rule.isHghubx || rule.isLinkForm) return const [];
    final myUrl = haikuoSearchUrl(rule, query, 1);
    final Map<String, dynamic> envelope;
    if (rule.isPagesForm) {
      envelope = await _runScript(
        script: _entryScript('search'),
        myUrl: myUrl,
        page: 1,
        cls: '',
        keyword: query,
        type: 'search',
      );
    } else if (haikuoIsJsScript(rule.searchFind)) {
      envelope = await _runScript(
        script: rule.searchFind,
        myUrl: myUrl,
        page: 1,
        cls: '',
        keyword: query,
        type: 'search',
      );
    } else if (rule.searchFind.isNotEmpty && rule.searchFind.trim() != '*') {
      // searchFind 为 '*' 的官方语义是「搜索同列表」：不走声明式
      // '*'（恒空），回落 find_rule（文档对齐批补）。
      envelope = await _runScript(
        script:
            '__hkRunDeclarative(${jsonEncode(rule.searchFind)}, "search")',
        myUrl: myUrl,
        page: 1,
        cls: '',
        keyword: query,
        type: 'search',
      );
    } else if (rule.findRuleIsSelector) {
      envelope = await _runScript(
        script:
            '__hkRunDeclarative(${jsonEncode(rule.findRule)}, "search")',
        myUrl: myUrl,
        page: 1,
        cls: '',
        keyword: query,
        type: 'search',
      );
    } else {
      // C3：search_url/searchFind 是一等字段（searchFind 的
      // JS/声明式/'*' 各路已在上面接完）；find_rule 是模块
      // home() 形态、规则又没声明 searchFind 时，搜索入口就是
      // 模块自家 search()——MY_URL 已按 search_url 模板组好
      // （kw 在内）、MY_KEYWORD 也已注入，改调它；模块没这面
      // 或跑挂才回落 find_rule＋keyword 旧路（最后手段）。
      final moduleSearch = rule.searchFind.isEmpty
          ? _moduleSearchScript()
          : null;
      Map<String, dynamic>? searched;
      if (moduleSearch != null) {
        try {
          searched = await _runScript(
            script: moduleSearch,
            myUrl: myUrl,
            page: 1,
            cls: '',
            keyword: query,
            type: 'search',
          );
        } catch (_) {
          searched = null;
        }
      }
      envelope = searched ??
          await _runScript(
            script: rule.findRule,
            myUrl: myUrl,
            page: 1,
            cls: '',
            keyword: query,
            type: 'search',
          );
    }
    final items = haikuoMapCatalogItems(
      _itemsOf(envelope),
      fromSearch: true,
      declaredClasses: rule.classes,
      defaultColType: rule.colType,
    );
    _rememberItemIndexes(items);
    return items;
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async {
    final cached = _detailCache[seriesId];
    if (cached != null) return cached;
    if (rule.isHghubx) {
      // 壳面统一走原生：详情页照常打开，数据等 HGhubX 运行
      // 宿主批补齐——这一项单独降级，不整站回落。
      throw StateError('这条 HGhubX 规则的详情暂时打不开（运行宿主还没补齐）');
    }
    final fromSearch = seriesId.startsWith('\u0002');
    final detailUrl = fromSearch ? seriesId.substring(1) : seriesId;

    // @rule= 子页条目：地址里自带详情脚本，直接求值。
    final ruleIdx = detailUrl.indexOf('@rule=');
    if (ruleIdx >= 0) {
      final base = detailUrl.substring(0, ruleIdx);
      var code = detailUrl.substring(ruleIdx + '@rule='.length);
      if (code.startsWith('.js:')) code = code.substring(4);
      if (code.startsWith('js:')) code = code.substring(3);
      // 与 lazy 分支同口径：全角 ＆ 还原、fyIndex 按上级列表
      // 下标替换（文档对齐批补；此前 @rule 分支两样都缺）。
      code = _applyFyIndex(code.replaceAll('＆', '&'), seriesId);
      // @rule 后跟选择器链（非 JS）时走声明式求值，与详情候选
      // 链同路；JS 形态直跑。
      final looksJs = haikuoIsJsScript(code) ||
          code.contains('function') ||
          code.contains('=>') ||
          code.contains('return') ||
          RegExp(r'\$\.\w+\s*\(').hasMatch(code);
      final script = code.contains('&&') && !looksJs
          ? '__hkRunDeclarative(${jsonEncode(code)}, "detail")'
          : code;
      final envelope = await _runScript(
        script: script,
        myUrl: base,
        page: 1,
        cls: '',
        type: 'detail',
        timeoutMs: 45000,
      );
      final detail = haikuoMapDetailItems(
        _itemsOf(envelope),
        fallbackId: seriesId,
        fallbackTitle: program.name,
        fallbackCover: '',
        defaultColType: rule.detailColType,
      );
      _detailCache[seriesId] = detail;
      return detail;
    }
    if (detailUrl.startsWith('hiker://empty')) {
      throw StateError('这条内容没有详情页');
    }

    // link 型：直链条目自身即一集；网页条目进页找媒体直链，
    // 找不到就开详情页给中文说明（单项降级，不整站回落）。
    if (rule.isLinkForm) {
      final DramaSiteDetail detail;
      if (haikuoIsMediaUrl(detailUrl)) {
        detail = DramaSiteDetail(
          id: seriesId,
          title: program.name,
          cover: '',
          episodes: [
            DramaSiteEpisode(
              videoId: detailUrl,
              title: '正片',
              seriesId: seriesId,
            ),
          ],
        );
      } else {
        final envelope = await _runScript(
          script: '__hkRunLinkDetail(${jsonEncode(detailUrl)})',
          myUrl: detailUrl,
          page: 1,
          cls: '',
          type: 'detail',
          timeoutMs: 45000,
        );
        final mapped = haikuoMapDetailItems(
          _itemsOf(envelope),
          fallbackId: seriesId,
          fallbackTitle: program.name,
          fallbackCover: '',
          defaultColType: rule.detailColType,
        );
        detail = mapped.episodes.isNotEmpty
            ? mapped
            : DramaSiteDetail(
                id: seriesId,
                title: program.name,
                cover: '',
                synopsis: '这个链接打开的是网页内容，壳里没找到能直接播放的地址。',
                episodes: const [],
              );
      }
      _detailCache[seriesId] = detail;
      return detail;
    }

    // 详情脚本选择：JS 形态优先（搜索来路先看 sdetail），没有
    // JS 候选时用选择器链候选走声明式求值；pages 小程序型走
    // 入口页模块的 detail 面。
    var script = '';
    if (rule.isPagesForm) {
      script = _entryScript('detail');
    } else {
      final candidates = fromSearch
          ? [rule.sdetailFindRule, rule.detailFindRule, rule.findRule]
          : [rule.detailFindRule, rule.sdetailFindRule, rule.findRule];
      for (final c in candidates) {
        if (haikuoIsJsScript(c)) {
          script = c;
          break;
        }
      }
      if (script.isEmpty) {
        for (final c in candidates) {
          final chain = c.trim();
          if (chain.isNotEmpty && chain != '*') {
            script = '__hkRunDeclarative(${jsonEncode(chain)}, "detail")';
            break;
          }
        }
      }
      if (script.isEmpty) {
        // 没有任何详情脚本：用列表脚本以详情地址重跑（运行时
        // 对无二级脚本的规则同此形态），结果按详情形态解读。
        script = rule.findRule;
      }
    }
    script = _applyFyIndex(script, seriesId);
    final envelope = await _runScript(
      script: script,
      myUrl: detailUrl,
      page: 1,
      cls: '',
      type: 'detail',
      timeoutMs: 45000,
    );
    final detail = haikuoMapDetailItems(
      _itemsOf(envelope),
      fallbackId: seriesId,
      fallbackTitle: program.name,
      fallbackCover: '',
      defaultColType: fromSearch && rule.sdetailColType.isNotEmpty
          ? rule.sdetailColType
          : rule.detailColType,
    );
    if (detail.episodes.isEmpty && detail.title == program.name) {
      // 详情脚本跑通但没产出任何详情形态：如实报空，不冒充。
      throw StateError('该规则没有返回详情数据');
    }
    _detailCache[seriesId] = detail;
    return detail;
  }

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async {
    final source = await _resolvePlayPayload(episode.videoId, depth: 0);
    return _withDefaultPlayHeaders(source);
  }

  /// 取流兜底请求头（2026-12-06 用户实报「有分类有列表但播不了」）：
  /// 海阔规则站多半是盗链型 CDN，规则没写头时壳里等于裸连，m3u8 直接
  /// 被 403/404——分类和列表都正常，一点播放就死。
  ///
  /// 逐项补齐（2026-12-07 再修）：规则自己给了 Referer 但没给 UA（
  /// `;{Referer@…}` 语法就是这种），旧写法「有头就整块不动」会把 UA
  /// 也放过——部分 CDN 两个都要，仍然 403。现在只补「缺的那一项」，
  /// 规则写了的头一个字节都不改。
  DramaPlaySource _withDefaultPlayHeaders(DramaPlaySource source) {
    if (!RegExp(r'^https?://').hasMatch(source.url)) return source;
    final headers = <String, String>{...source.headers};
    final lowerKeys = {for (final key in headers.keys) key.toLowerCase()};
    var changed = false;
    if (!lowerKeys.contains('user-agent')) {
      headers['User-Agent'] = rule.ua.isNotEmpty
          ? rule.ua
          : defaultHaikuoPlayUa;
      changed = true;
    }
    if (!lowerKeys.contains('referer')) {
      final referer = _siteOrigin();
      if (referer.isNotEmpty) {
        headers['Referer'] = referer;
        changed = true;
      }
    }
    if (!changed) return source;
    return DramaPlaySource(
      url: source.url,
      keyHex: source.keyHex,
      variants: source.variants,
      headers: headers,
      subs: source.subs,
      originalUrl: source.originalUrl,
      forceMpv: source.forceMpv,
    );
  }

  /// 规则自报的站点源（host / url / 入口页）取 scheme://host/，都给不出
  /// 来时返回空串（就不带 referer，只带 UA）。
  String _siteOrigin() {
    for (final candidate in [
      program.host,
      program.url,
      rule.url,
      // 规则自报的图标与搜索地址：MissAV 这类自定义规则 url 是
      // `hiker://empty##fyclass##fypage` 模板、host 为空，站点主域只
      // 出现在 icon / search_url 里。取流兜底非要站点 referer 不可
      // （surrit 这类盗链 CDN 裸取一律 403），所以这两处也要认。
      program.icon,
      rule.searchUrl,
    ]) {
      final origin = _haikuoOriginOf(candidate);
      if (origin.isNotEmpty) return origin;
    }
    return '';
  }

  Future<DramaPlaySource> _resolvePlayPayload(
    String payload, {
    required int depth,
  }) async {
    var raw = payload.trim();
    if (raw.isEmpty) throw StateError('该集没有播放地址');

    // #isVideo=true# 的语义先记下（P8 补）：旗标本体在入口先行剥掉
    // （行 10 R5，见下）；无等号的 #isVideo# 裸形在原版同为视频
    // 信号，一并认。
    final forceVideo =
        haikuoHasFlag(raw, 'isVideo') || raw.contains('#isVideo#');
    final ignoreVideo = haikuoHasFlag(raw, 'ignoreVideo');

    // 行 10 R5：旗标先剥（行 1 P7 的 haikuoStripFlags）再剥头段——
    // 头段正则要求 `;{...}` 在串尾，`地址;{头}#isVideo=true#` 形态
    // 下头段不在尾部、解析失败；先剥旗标则旗标在头段前/后两向都通。
    // 后段的 haikuoSplitPageFlags 保留作兜底（递归入参已剥过时无动作）。
    raw = haikuoStripFlags(raw);

    // 海阔官方链接尾部头语法：`地址;{Referer@页面地址}`（多对用 && 连）。
    // 官方 App 播放器按这段带头取流；壳里以前把整串当地址，播放器拿着
    // 带花括号的「地址」必然取不到——MissAV v2 这类规则正是靠它带
    // Referer 过 surrit 的来源校验（官方 App 能播、壳里播不了）。
    final suffix = splitHaikuoPlayHeaderSuffix(raw);
    raw = suffix.url;

    // @headers={...} 段：抽出请求头并从地址里摘掉。
    var headers = <String, String>{...suffix.headers};
    final headersIdx = raw.indexOf('@headers=');
    if (headersIdx >= 0) {
      final jsonStart = raw.indexOf('{', headersIdx);
      if (jsonStart > 0) {
        var depthBraces = 0;
        var end = -1;
        for (var i = jsonStart; i < raw.length; i++) {
          if (raw[i] == '{') depthBraces++;
          if (raw[i] == '}') {
            depthBraces--;
            if (depthBraces == 0) {
              end = i;
              break;
            }
          }
        }
        if (end > jsonStart) {
          try {
            final decoded = jsonDecode(raw.substring(jsonStart, end + 1));
            if (decoded is Map) {
              headers = {
                for (final e in decoded.entries) '${e.key}': '${e.value}',
              };
            }
          } catch (_) {}
          raw = (raw.substring(0, headersIdx) + raw.substring(end + 1)).trim();
        }
      }
    }

    if (raw.startsWith('toast://')) {
      final message = raw.substring('toast://'.length).trim();
      throw StateError(message.isEmpty ? '解析失败' : message);
    }

    final playJson = haikuoParsePlayJson(raw);
    if (playJson != null) return _playSourceFromJson(playJson, headers);

    final lazyIdx = raw.indexOf('@lazyRule=');
    if (lazyIdx >= 0) {
      if (depth >= 2) throw StateError('解析跳转太深，放弃');
      final base = raw.substring(0, lazyIdx);
      var code = raw
          .substring(lazyIdx + '@lazyRule='.length)
          .replaceAll('＆', '&');
      if (code.startsWith('.js:')) code = code.substring(4);
      if (code.startsWith('js:')) code = code.substring(3);
      if (RegExp(r'^https?://').hasMatch(code)) {
        return DramaPlaySource(url: code, headers: headers);
      }
      // 选择器链与 JS 的分界：链是 $.选择器&&$.选择器 的纯
      // 选择器拼接（无函数调用、无语句）；带 $.方法( 调用、
      // function/return/分号的一律是 JS，交给求值。早期口径把
      // 「含 $.」当 JS 证据，$.a&&$.b 这种纯链会被误放行。
      final looksJs = code.startsWith('(') ||
          code.contains('function') ||
          code.contains('=>') ||
          code.contains('return') ||
          code.contains(';') ||
          RegExp(r'\$\.\w+\s*\(').hasMatch(code);
      if (code.contains('&&') && !looksJs) {
        // 纯选择器链 lazy（适配批 G8）：他家口径是把链作用到
        // input 页面的抓取结果上取址——编译成等价 lazy 代码
        // 走下面同一条求值路，不再直接报不支持。
        code = 'pd(fetch(input), ${jsonEncode(code)})';
      }
      final vars = await _varsStore.read();
      final seed = await _savedFilesSeed();
      final assembled = buildHaikuoEvalScript(
        cryptoFactorySource: _cryptoFactorySource,
        vars: vars,
        myUrl: base,
        page: 1,
        cls: '',
        rule: rule.raw,
        ua: rule.ua,
        preRule: rule.preRule,
        lazyCode: code,
        lazyInput: base,
        pages: rule.pages,
        xpages: _xpagesResolver == null ? const {} : await _xpages(),
        savedFiles: seed.contents,
        savedFileNames: seed.names,
      );
      dynamic result;
      try {
        result = await _evalFn(assembled, timeoutMs: 45000);
      } catch (e) {
        debugPrint('海阔 lazy 解析失败（${program.name}）：$e');
        throw StateError('播放解析失败，请稍后重试');
      }
      if (result is! Map) throw StateError('播放解析没有返回结果');
      final envelope = {for (final e in result.entries) '${e.key}': e.value};
      final newVars = envelope['vars'];
      if (newVars is Map) {
        await _varsStore.write({
          for (final e in newVars.entries) '${e.key}': e.value,
        });
      }
      // lazy 里 saveFile 的文件先落点，再递归解析返回值——返回值
      // 常正是 getPath 的 hiker://files/ 址，落点慢一步就解析不到。
      await _applyEnvelopeFiles(envelope);
      _applyEnvelopeProxies(envelope);
      final lazy = envelope['lazy'];
      if (lazy is Map) {
        final lazyMap = {for (final e in lazy.entries) '${e.key}': e.value};
        final urls = lazyMap['urls'];
        if (urls is List && urls.isNotEmpty) {
          return _playSourceFromJson(lazyMap, headers);
        }
        // 媒体对象形（原版 lazy 归一表）：只有 url（可再带头/
        // 字幕等键）时整包交播放层，此前只认 urls 形、这种
        // 回包直接报没地址。
        final normalized = haikuoNormalizePlayObject(lazyMap);
        if (normalized != null) {
          return _playSourceFromJson(normalized, headers);
        }
        throw StateError('播放解析没有返回地址');
      }
      if (lazy is String && lazy.trim().isNotEmpty) {
        final next = await _resolvePlayPayload(lazy, depth: depth + 1);
        if (headers.isEmpty) return next;
        return DramaPlaySource(
          url: next.url,
          headers: {...headers, ...next.headers},
          variants: next.variants,
          subs: next.subs,
        );
      }
      // 无返回值但规则 toast 了：原版归一成 toast://<文案> 交
      // 原生侧出提示，这里同口径把文案当失败原因抛出。
      final lazyToasts = envelope['toasts'];
      if (lazyToasts is List && lazyToasts.isNotEmpty) {
        throw StateError('${lazyToasts.first}');
      }
      throw StateError('播放解析没有返回地址');
    }

    if (raw.startsWith('hiker://lazy#')) {
      // 一期 WebView 内存 lazyMap 的产物：离开运行页无从解析。
      throw StateError('该集链接只在规则原页面里有效');
    }
    if (raw.startsWith('hiker://proxy/')) {
      // startProxyServer 的回放（适配批 G7）：规则先前求值里
      // 登记的服务代码随信封进了静态表，这里按 id 取码、以
      // lazy 同路重放（MY_PARAMS＝地址查询参数、input 为空），
      // 返回值按他家口径即响应：清单正文（#EXTM3U）落内存
      // 文件经本地代理出址（行 2 文件族已落，可直用）、地址/
      // 播放 JSON 递归走普通解析。没登记到代码时中文点名，
      // 不静默假播。Map 形回值与 lazy 分支同口径：urls 数组形
      // 优先，媒体对象形（行 10 R2）归一化后承接。
      if (depth >= 2) throw StateError('解析跳转太深，放弃');
      var rest = raw.substring('hiker://proxy/'.length);
      final hashAt = rest.indexOf('#');
      if (hashAt >= 0) rest = rest.substring(0, hashAt);
      final qAt = rest.indexOf('?');
      final idPart = qAt >= 0 ? rest.substring(0, qAt) : rest;
      final proxyId = idPart.split('/').first.trim();
      final proxyCode = _proxyServersByProgram[program.id]?[proxyId];
      if (proxyCode == null || proxyCode.isEmpty) {
        throw StateError('该集用了规则的本地代理服务，但壳内没有登记到它的服务代码');
      }
      var proxyParams = <String, dynamic>{};
      if (qAt >= 0) {
        try {
          proxyParams = Map<String, dynamic>.from(
            Uri.splitQueryString(rest.substring(qAt + 1)),
          );
        } catch (_) {
          proxyParams = <String, dynamic>{};
        }
      }
      final proxyVars = await _varsStore.read();
      final proxySeed = await _savedFilesSeed();
      final proxyAssembled = buildHaikuoEvalScript(
        cryptoFactorySource: _cryptoFactorySource,
        vars: proxyVars,
        myUrl: raw,
        page: 1,
        cls: '',
        rule: rule.raw,
        ua: rule.ua,
        preRule: rule.preRule,
        lazyCode: proxyCode,
        lazyInput: '',
        pages: rule.pages,
        xpages: _xpagesResolver == null ? const {} : await _xpages(),
        type: 'play',
        params: proxyParams,
        savedFiles: proxySeed.contents,
        savedFileNames: proxySeed.names,
      );
      dynamic proxyResult;
      try {
        proxyResult = await _evalFn(proxyAssembled, timeoutMs: 45000);
      } catch (e) {
        debugPrint('海阔本地代理服务求值失败（${program.name}）：$e');
        throw StateError('播放解析失败，请稍后重试');
      }
      if (proxyResult is! Map) throw StateError('播放解析没有返回结果');
      final proxyEnvelope = {
        for (final e in proxyResult.entries) '${e.key}': e.value,
      };
      final proxyNewVars = proxyEnvelope['vars'];
      if (proxyNewVars is Map) {
        await _varsStore.write({
          for (final e in proxyNewVars.entries) '${e.key}': e.value,
        });
      }
      await _applyEnvelopeFiles(proxyEnvelope);
      _applyEnvelopeProxies(proxyEnvelope);
      final proxyLazy = proxyEnvelope['lazy'];
      if (proxyLazy is Map) {
        final proxyLazyMap = {
          for (final e in proxyLazy.entries) '${e.key}': e.value,
        };
        final urls = proxyLazyMap['urls'];
        if (urls is List && urls.isNotEmpty) {
          return _playSourceFromJson(proxyLazyMap, headers);
        }
        // 媒体对象形与 lazy 分支同口径（行 10 R2）：只有 url 时
        // 归一化后承接。合并树代理分支只走归一化；此处保留
        // urls 优先是他树既有行为，不丢、不改。
        final normalized = haikuoNormalizePlayObject(proxyLazyMap);
        if (normalized != null) {
          return _playSourceFromJson(normalized, headers);
        }
        throw StateError('播放解析没有返回地址');
      }
      if (proxyLazy is String && proxyLazy.trim().isNotEmpty) {
        final text = proxyLazy.trim();
        if (text.startsWith('#EXTM3U')) {
          final key = 'proxy/$proxyId.m3u8';
          final bytes = Uint8List.fromList(utf8.encode(text));
          _savedFileMemory[key] = bytes;
          final served = await _serveSavedFile(key, bytes);
          return DramaPlaySource(url: served, headers: headers);
        }
        final next = await _resolvePlayPayload(text, depth: depth + 1);
        if (headers.isEmpty) return next;
        return DramaPlaySource(
          url: next.url,
          headers: {...headers, ...next.headers},
          variants: next.variants,
          subs: next.subs,
        );
      }
      final proxyToasts = proxyEnvelope['toasts'];
      if (proxyToasts is List && proxyToasts.isNotEmpty) {
        throw StateError('${proxyToasts.first}');
      }
      throw StateError('播放解析没有返回地址');
    }
    if (raw.startsWith('hiker://files/')) {
      // saveFile 本地化文件的取址（文件批补）：规则把处理好的
      // 清单/文件以 getPath 的 hiker://files/<名> 交回来（cacheM3u8
      // 形态尾巴还带 ##原址，一并摘掉），壳按名取落盘字节、经
      // 本地代理出给播放器。此前原生路没有这一支：地址会被当成
      // 普通媒体址原样塞给播放器、必然播不了。
      var name = raw.substring('hiker://files/'.length);
      final hashAt = name.indexOf('#');
      if (hashAt >= 0) name = name.substring(0, hashAt);
      // 垫片规范化后键保留子路径：整段相对路径作键（内存全路径
      // 键优先、落盘层按 basename 兜底，见 _readSavedFile）。
      final key = Uri.decodeComponent(name).trim();
      if (!_isSavedFileKey(key)) {
        throw StateError('该集链接无法解析播放');
      }
      final bytes = await _readSavedFile(key);
      if (bytes == null) {
        throw StateError('规则存下的本地文件找不到了：$key');
      }
      final served = await _serveSavedFile(key, bytes);
      return DramaPlaySource(url: served, headers: headers);
    }
    // 页面旗标（`#isVideo=true#`、`#immersiveTheme#`、`#m3u8#` 等）只是
    // 渲染提示，不属于地址本身。原样交给播放器会把直链读坏（取流层
    // 按整串做 URL，`#` 之后被当锚点丢掉时签名 query 也跟着错位），
    // 更会把「视频页」判成未知协议。Jable 这类小程序的选集正是
    // `https://…/x.m3u8#isVideo=true#` 与 `video://<播放页>` 两种形态。
    final flagSplit = haikuoSplitPageFlags(raw);
    if (flagSplit.url != raw) {
      raw = flagSplit.url;
      if (raw.isEmpty) throw StateError('该集没有播放地址');
    }

    // TVBox 内部协议：`video://` 只表示「后面这是视频页/直链」。
    // 剥掉前缀接着按地址走：直链直接播，视频页进下面的二次解析。
    if (raw.startsWith('video://')) {
      final inner = raw.substring('video://'.length).trim();
      if (inner.isEmpty) throw StateError('该集没有播放地址');
      if (depth >= 2) throw StateError('解析跳转太深，放弃');
      return _resolvePlayPayload(inner, depth: depth + 1);
    }

    if (haikuoIsMediaUrl(raw) ||
        (forceVideo &&
            !ignoreVideo &&
            (raw.startsWith('http://') || raw.startsWith('https://')))) {
      return DramaPlaySource(url: raw, headers: headers);
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      // 播放页二次解析（同病自查批移交）：选集给的是播放页
      // 网址时进页抓真地址（MacCMS 的 player_aaaa / 页内直链），
      // 杏色吧类规则靠这一环才播得了；抓不到才如实报空。
      if (depth >= 2) throw StateError('解析跳转太深，放弃');
      final envelope = await _runScript(
        script: headers.isEmpty
            ? '__hkResolvePlayPage(${jsonEncode(raw)})'
            : '__hkResolvePlayPage(${jsonEncode(raw)}, ${jsonEncode(headers)})',
        myUrl: raw,
        page: 1,
        cls: '',
        timeoutMs: 45000,
      );
      for (final item in _itemsOf(envelope)) {
        if (item is! Map) continue;
        final found = haikuoItemUrl(item);
        if (found.isEmpty || found == raw) continue;
        final next = await _resolvePlayPayload(found, depth: depth + 1);
        if (headers.isEmpty) return next;
        return DramaPlaySource(
          url: next.url,
          headers: {...headers, ...next.headers},
          variants: next.variants,
          subs: next.subs,
        );
      }
      throw StateError('该集的播放页里没找到能播的地址');
    }
    throw StateError('该集链接无法解析播放');
  }

  DramaPlaySource _playSourceFromJson(
    Map<String, dynamic> json,
    Map<String, String> fallbackHeaders,
  ) {
    // 每条地址先经统一解析器拆头段后缀：播放 JSON/媒体对象的
    // url 字段同样可以内嵌 `;{头@值}`（社区规则的常见写法），
    // 此前整段原样进 DramaPlaySource.url——后缀既让地址本身
    // 失效、头也永不下发（行 10 R1）。解析器用他树既有的
    // splitHaikuoPlayHeaderSuffix（R5 已统一转义口径），不另引。
    final entries = <({String url, Map<String, String> headers})>[
      for (final u in (json['urls'] as List))
        if ('$u'.isNotEmpty) splitHaikuoPlayHeaderSuffix('$u'),
    ];
    if (entries.isEmpty) throw StateError('播放数据里没有地址');
    final urls = [for (final e in entries) e.url];
    final names = json['names'];
    final rawHeaders = json['headers'];
    Map<String, String> jsonHeadersAt(int i) {
      if (rawHeaders is Map) {
        return {
          for (final e in rawHeaders.entries) '${e.key}': '${e.value}',
        };
      }
      if (rawHeaders is List && i < rawHeaders.length) {
        final entry = rawHeaders[i];
        if (entry is Map) {
          return {
            for (final e in entry.entries) '${e.key}': '${e.value}',
          };
        }
      }
      return const {};
    }

    // 主源头口径：兜底头 < 地址头段 < JSON 结构化头（结构化是
    // 规则明确给的，优先于内嵌头段）；变体线路的头因
    // DramaPlayVariant 没有头字段无法随行，其头段/结构化头并入
    // 主源头表里尚缺的键（播放漏斗本来就以主源头给每条线路
    // 注册代理，同 Referer 多线路共用是常态；与 play_bridge
    // 同口径的已知限制）。
    final headers = <String, String>{
      ...fallbackHeaders,
      ...entries.first.headers,
      ...jsonHeadersAt(0),
    };
    for (var i = 1; i < entries.length; i++) {
      for (final e in {...entries[i].headers, ...jsonHeadersAt(i)}.entries) {
        headers.putIfAbsent(e.key, () => e.value);
      }
    }
    final subtitle = '${json['subtitle'] ?? ''}'.trim();
    var subtitleFormat = '';
    if (subtitle.isNotEmpty) {
      final path = subtitle.split('?').first.toLowerCase();
      for (final ext in const ['srt', 'vtt', 'ass', 'ttml']) {
        if (path.endsWith('.$ext')) {
          subtitleFormat = ext;
          break;
        }
      }
    }
    return DramaPlaySource(
      url: urls.first,
      headers: headers,
      subs: [
        if (subtitle.isNotEmpty)
          ExternalSubtitle(url: subtitle, format: subtitleFormat),
      ],
      variants: [
        for (var i = 1; i < urls.length; i++)
          DramaPlayVariant(
            name: names is List && i < names.length && '${names[i]}'.isNotEmpty
                ? '${names[i]}'
                : '线路${i + 1}',
            url: urls[i],
          ),
      ],
    );
  }
}

/// 按 programId 建客户端的共享变量仓缓存：clientFor 每次调用都
/// 新建客户端，变量仓必须按规则共享，否则 getVar/storage0 跨
/// 调用即丢。
final Map<String, HaikuoVarsStore> _haikuoVarsStores = {};

/// 工厂：按 programId 从仓库取程序建客户端。三期零回落：
/// 不再过形态探针——任何形态都出客户端、走壳原生面；经典
/// 规则回 [HaikuoSiteContentClient]，HGhubX 规则回
/// [HghubxSiteContentClient]，同为 [DramaSiteContentClient]；
/// 只有仓库里没有这个程序、或规则数据读不出来时回 null。
Future<DramaSiteContentClient?> haikuoClientForProgramId(
  String programId, {
  required HaikuoStore store,
  HaikuoEvalFn? evalFn,
}) async {
  final programs = await store.list();
  HaikuoProgram? program;
  for (final p in programs) {
    if (p.id == programId) {
      program = p;
      break;
    }
  }
  if (program == null) return null;

  var varsStore = _haikuoVarsStores[program.id];
  Directory? storeRoot;
  if (varsStore == null) {
    File? varsFile;
    try {
      storeRoot = await store.root;
      varsFile = File('${storeRoot.path}/site_vars/${program.id}.json');
    } catch (_) {
      varsFile = null;
    }
    varsStore = HaikuoVarsStore(file: varsFile);
    _haikuoVarsStores[program.id] = varsStore;
  } else {
    try {
      storeRoot = await store.root;
    } catch (_) {
      storeRoot = null;
    }
  }
  if (program.ruleType == 'hghubX') {
    final manifest = HghubxManifest.tryParse(program);
    if (manifest == null) return null;
    return HghubxSiteContentClient(
      program: program,
      manifest: manifest,
      evalFn: evalFn,
      varsStore: varsStore,
    );
  }
  final rule = HaikuoRuleData.tryParse(program);
  if (rule == null) return null;
  return HaikuoSiteContentClient(
    program: program,
    rule: rule,
    evalFn: evalFn,
    varsStore: varsStore,
    filesRoot: storeRoot,
    // 跨规则子页（G1b）：按标题现查仓库——规则增删后引用关系
    // 随之更新，不吃工厂这一刻的快照。
    xpagesResolver: (title) async {
      final all = await store.list();
      for (final p in all) {
        final other = HaikuoRuleData.tryParse(p);
        if (other != null && other.title == title) return other.pages;
      }
      return const {};
    },
  );
}

/// 剥海阔官方播放地址的尾部请求头：`地址;{Referer@页面地址&&User-Agent@x}`。
///
/// 官方 App（海阔 5.x）和社区规则库把这套当标准语法用，播放器按这里
/// 的头取流（MissAV v2 就是回 `m3u8;{Referer@详情页}`）。壳里前端运行
/// 页早有同款实现（haikuo_runtime_html.dart 的 extractPlayHeaderSuffix），
/// 但影视区走的壳内站点客户端没有——整串被当地址，播放器直接取不到。
/// 口径与运行页一致：只认最尾部一段花括号、成对用 `&&` 分隔、值里的
/// `；；`（全角）与 `;;`（ASCII）都还原成分号（行 10 R5：官方社区
/// 两写法并存，全角先、ASCII 后）；解析不出键值就原样返回。
({String url, Map<String, String> headers}) splitHaikuoPlayHeaderSuffix(
  String text,
) {
  final match = RegExp(r';\{([^{}]*)\}\s*$').firstMatch(text);
  if (match == null) return (url: text, headers: const {});
  final headers = <String, String>{};
  for (final pair in match.group(1)!.split('&&')) {
    final at = pair.indexOf('@');
    if (at <= 0) continue;
    final key = pair.substring(0, at).trim();
    final value = pair
        .substring(at + 1)
        .replaceAll('；；', ';')
        .replaceAll(';;', ';');
    if (key.isEmpty || value.isEmpty) continue;
    headers[key] = value;
  }
  if (headers.isEmpty) return (url: text, headers: const {});
  return (url: text.substring(0, match.start), headers: headers);
}

/// 从规则里的地址推导站点 origin（`scheme://host/`），推导不出回空串。
///
/// 2026-12-06 修：绝大多数规则（备份库里 2431/2943 条）地址是
/// `hiker://empty##https://站点/…` 这种虚拟页前缀。旧实现直接
/// `Uri.tryParse` 拿到的是 `hiker` 协议 + `empty` 主机，于是给播放器
/// 补出来的 Referer 是 `hiker://empty/`——一个不存在的地址，盗链 CDN
/// 见到直接 403。表现就是「分类和列表都正常，一点播放就死」。
/// 这里只认真正的 http(s)：`##` 后面嵌着的真地址优先，裸域名补 https。
final RegExp _haikuoHttpInText = RegExp(r'''https?://[^\\s#'"]+''');

String _haikuoOriginOf(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return '';
  if (!text.contains('://') &&
      RegExp(
        r'^[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z]{2,}(:\d+)?(/|$)',
      ).hasMatch(text)) {
    text = 'https://$text';
  }
  if (text.startsWith('hiker://') ||
      text.startsWith('pics://') ||
      text.startsWith('video://')) {
    final embedded = _haikuoHttpInText.firstMatch(text);
    if (embedded == null) return '';
    text = embedded.group(0)!;
  }
  final uri = Uri.tryParse(text);
  if (uri == null) return '';
  if (uri.scheme != 'http' && uri.scheme != 'https') return '';
  if (uri.host.isEmpty) return '';
  return '${uri.scheme}://${uri.host}/';
}
