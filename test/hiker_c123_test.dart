// C1/C2/C3 跟进修复（Jable 审计批第五节定根）的客户端级断言：
//
// - C1：lazyRule 型导航项（点按 putMyVar 切分类）要收割成壳分类，
//   catalog 时先执行 lazy 副作用再跑 find_rule；
// - C2：变量驱动型规则的页码经其 nav lazy 复位为 '1' 的页码变量
//   回灌，hasMore 结合信封 pager 总页数收口，同页守卫防无限预取；
// - C3：find_rule 是模块 home() 形态且未声明 searchFind 时，搜索
//   走模块自家 search()，失败才回落 find_rule。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

/// 变量驱动型规则的罐头执行器：按组装脚本特征回放——lazy 导航
/// 脚本按 Jable lazy 形态做变量副作用（IIFE 实参写分类变量、页码
/// 变量复位 '1'），home() 按变量仓里的 jb_cat/jb_page 出卡，
/// search() 出搜索卡。honorPage=false 时 home() 无视页码变量恒
/// 回第一页（验同页守卫）；failSearch 时模块 search 抛错（验回落）。
class _VarRuleEval {
  _VarRuleEval({this.honorPage = true, this.withPager = true, this.failSearch = false});

  final bool honorPage;
  final bool withPager;
  final bool failSearch;
  final List<String> scripts = [];
  int lazyRuns = 0;
  int homeRuns = 0;
  int searchRuns = 0;

  Map<String, dynamic> _varsOf(String script) {
    final start = script.indexOf('var __HK_VARS = ');
    if (start < 0) return {};
    final brace = script.indexOf('{', start);
    if (brace < 0) return {};
    var depth = 0;
    for (var i = brace; i < script.length; i++) {
      if (script[i] == '{') depth++;
      if (script[i] == '}') {
        depth--;
        if (depth == 0) {
          final decoded = jsonDecode(script.substring(brace, i + 1));
          if (decoded is Map) {
            return {for (final e in decoded.entries) '${e.key}': e.value};
          }
          return {};
        }
      }
    }
    return {};
  }

  Map<String, dynamic> _env(Map<String, dynamic> vars, List<dynamic> items) => {
    '__hkEnvelope': 1,
    'vars': vars,
    'items': items,
  };

  static String _navItem(int i) =>
      '#noLoading##noRecordHistory#@lazyRule=.js:(function (s) {\n'
      " putMyVar('jb_cat', s);\n putMyVar('jb_page', '1');\n"
      " refreshPage(true);\n return 'hiker://empty';\n })(\"$i\")";

  List<dynamic> _homeItems(Map<String, dynamic> vars) {
    final cat = int.tryParse('${vars['jb_cat'] ?? '0'}') ?? 0;
    var pg = int.tryParse('${vars['jb_page'] ?? '1'}') ?? 1;
    if (!honorPage) pg = 1;
    return [
      for (var i = 0; i < 3; i++)
        {
          'title': i == 0 ? '✓ 分类0' : '分类$i',
          'col_type': 'scroll_button',
          'url': _navItem(i),
        },
      if (withPager)
        {
          'title': '第 $pg 页 / 共 2 页',
          'url': 'hiker://empty',
          'col_type': 'text_center_1',
        },
      if (withPager && pg < 2)
        {
          'title': '下一页 ›',
          'col_type': 'text_center_1',
          'url': '#noLoading#@lazyRule=.js:(function (a) {\n'
              " var parts = String(a).split('|');\n"
              ' putMyVar(parts[0], String(parseInt(parts[1], 10) + 1));\n'
              " refreshPage(false);\n return 'hiker://empty';\n"
              ' })("jb_page|$pg")',
        },
      for (var n = 0; n < 4; n++)
        {
          'title': '片 c$cat p$pg n$n',
          'pic': 'https://img.example/x.jpg',
          'url': 'https://v.example/c$cat/p$pg/$n',
          'col_type': 'movie_3',
        },
    ];
  }

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    final vars = _varsOf(script);
    // lazy 导航脚本：主脚本就是 nav lazy 本体（MY_RULE 里的
    // find_rule 文本不含 putMyVar('jb_cat' 字样，不会误判）。
    if (script.contains("putMyVar('jb_cat', s)")) {
      lazyRuns++;
      final out = Map<String, dynamic>.of(vars);
      // lazy 码在组装脚本里有两种形态：主脚本直内联（合并树
      // C1 路）与 lazyCode 路的 JSON 转义（他树 _runCategoryTap
      // 路，实参引号前带反斜杠），两种都认。
      final arg =
          RegExp(r'\)\(\\*"(\d+)\\*"\)').firstMatch(script)?.group(1) ?? '0';
      out['jb_cat'] = arg;
      out['jb_page'] = '1';
      return _env(out, const []);
    }
    if (script.contains('.search()')) {
      searchRuns++;
      if (failSearch) throw StateError('search is not a function');
      return _env(vars, const [
        {
          'title': '搜索结果一',
          'pic': 'https://img.example/x.jpg',
          'url': 'https://v.example/search/1',
          'col_type': 'movie_3',
        },
      ]);
    }
    if (script.contains('.home()')) {
      homeRuns++;
      return _env(vars, _homeItems(vars));
    }
    return _env(vars, const []);
  }
}

HaikuoSiteContentClient _client(_VarRuleEval fake, String id) {
  final program = HaikuoProgram(
    id: id,
    name: '变量规则',
    kind: HaikuoKind.rule,
    rawJson: jsonEncode({
      'title': '变量规则',
      'url': 'hiker://empty',
      'col_type': 'movie_3',
      'find_rule': r'js:$.require("jb").home()',
      'search_url': 'hiker://empty?kw=**',
      'searchFind': '',
      'pages': [
        {'path': 'jb', 'rule': '/* jb module placeholder */'},
        {'path': 'uijb', 'rule': '/* ui placeholder */'},
      ],
    }),
  );
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: fake.call,
    varsStore: HaikuoVarsStore(),
  );
}

void main() {
  group('C1 lazy 导航收割与执行', () {
    // 收割断言不在此文件：C1 本体按接手审计跳过（他树已有等价
    // _navCategoryOf/_lazyTapOf/_navTaps/_runCategoryTap，id
    // 为 hknav: 形、无翻页钮排除），收割面由 Jable 真规则快照
    // 回放（hiker_c123_jable_live_test.dart）验证；这里只验
    // catalog 时 lazy 副作用先执行再跑 find_rule 这一共享行为。
    test('catalog(lazy 分类) 先执行 lazy 副作用再跑 find_rule', () async {
      final fake = _VarRuleEval();
      final client = _client(fake, 'c123-exec');
      final cats = await client.categories();
      final page = await client.catalog(cats[1].id, 1);
      expect(fake.lazyRuns, 1);
      expect(
        page.items.map((e) => e.id).toList(),
        [
          for (var n = 0; n < 4; n++) 'https://v.example/c1/p1/$n',
        ],
      );
    });
  });

  group('C2 页码回灌与 hasMore 收口', () {
    test('第二页经页码变量回灌、与第一页不重复，末页 hasMore 收口', () async {
      final fake = _VarRuleEval();
      final client = _client(fake, 'c123-paging');
      final cats = await client.categories();
      final p1 = await client.catalog(cats[2].id, 1);
      expect(p1.hasMore, isTrue);
      final p2 = await client.catalog(cats[2].id, 2);
      expect(
        p2.items.map((e) => e.id).toList(),
        [
          for (var n = 0; n < 4; n++) 'https://v.example/c2/p2/$n',
        ],
      );
      expect(
        p2.items.map((e) => e.id).toSet().intersection(
          p1.items.map((e) => e.id).toSet(),
        ),
        isEmpty,
      );
      expect(p2.hasMore, isFalse);
      // 回到第一页：页码变量复位，再出第一页。
      final p1b = await client.catalog(cats[2].id, 1);
      expect(p1b.items.map((e) => e.id).toList(),
          p1.items.map((e) => e.id).toList());
    });

    test('规则无视页码时同页守卫关掉 hasMore（防无限同页预取）', () async {
      final fake = _VarRuleEval(honorPage: false, withPager: false);
      final client = _client(fake, 'c123-dupguard');
      final cats = await client.categories();
      final p1 = await client.catalog(cats[0].id, 1);
      expect(p1.items, isNotEmpty);
      expect(p1.hasMore, isTrue);
      final p2 = await client.catalog(cats[0].id, 2);
      expect(p2.items.map((e) => e.id).toList(),
          p1.items.map((e) => e.id).toList());
      expect(p2.hasMore, isFalse);
    });
  });

  group('C3 搜索走规则自家入口', () {
    test('模块 home 型 find_rule 搜索改跑模块 search()', () async {
      final fake = _VarRuleEval();
      final client = _client(fake, 'c123-search');
      final items = await client.search('snos');
      expect(fake.searchRuns, 1);
      expect(
        fake.scripts.any((s) => s.contains('var MY_URL = "hiker://empty?kw=snos"')),
        isTrue,
      );
      expect(items.map((e) => e.id).toList(), [
        '\u0002https://v.example/search/1',
      ]);
    });

    test('模块 search 抛错时回落 find_rule，不整面失败', () async {
      final fake = _VarRuleEval(failSearch: true);
      final client = _client(fake, 'c123-search-fallback');
      final items = await client.search('snos');
      expect(fake.searchRuns, 1);
      expect(fake.homeRuns, greaterThanOrEqualTo(1));
      expect(items, isNotEmpty);
    });
  });
}
