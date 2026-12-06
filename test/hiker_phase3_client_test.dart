// 三期零回落：全形态规则走壳原生客户端的客户端级断言。
//
// - 小汤圆型（JS 驱动＋一级/二级/筛选齐全）：分类层级由规则
//   数据驱动、筛选每次选择回灌请求（断言组装脚本里的 MY_URL
//   分段与 fyarea/fyyear/fysort 全局随选择变化）；
// - 选择器链型：组装脚本走垫片声明式驱动 __hkRunDeclarative；
// - pages 小程序型：入口页模块经 $.require 摊平为数据面；
// - link 型：通用提取驱动＋详情直链/中文降级两路；
// - HGhubX：客户端照常出、目录/搜索回空、详情中文点名单项降级。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

String _read(String name) => File('test/fixtures/$name').readAsStringSync();

/// 罐头执行器：按组装脚本特征回放信封，并留存全部脚本供断言。
class _FakeEval {
  final List<String> scripts = [];

  Map<String, dynamic> _envelope(List<dynamic> items) => {
    '__hkEnvelope': 1,
    'vars': <String, dynamic>{},
    'items': items,
  };

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    // 判别口径：组装脚本里 MY_RULE 会把整条规则（含各面代码标记）
    // 原样带上，垫片本身也定义了各驱动函数名——只能按 MY_URL 与
    // 驱动调用点判别，不能按标记子串。
    if (script.contains('__HK_LAZY_SET = false')) {
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'lazy': 'https://cdn.example.com/t/2.m3u8',
      };
    }
    if (script.contains('var MY_URL = "https://api.tangyuan.example/detail/')) {
      return _envelope(const [
        {
          'title': '汤圆一号',
          'pic': 'https://img.example.com/t1.jpg',
          'desc': '全20集',
          'url': 'https://api.tangyuan.example/detail/1',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {'title': '逆袭人生。', 'col_type': 'rich_text'},
        {
          'title': '第1集',
          'url': 'https://cdn.example.com/t/1.m3u8',
          'col_type': 'text_2',
        },
        {
          'title': '第2集',
          'url':
              'https://api.tangyuan.example/play/2@lazyRule=.js:'
              '(function(){return input;})()',
          'col_type': 'text_2',
        },
      ]);
    }
    if (script.contains('var MY_URL = "https://api.tangyuan.example/search')) {
      return _envelope(const [
        {
          'title': '汤圆一号',
          'pic': 'https://img.example.com/t1.jpg',
          'desc': '全20集',
          'url': 'https://api.tangyuan.example/detail/1',
          'col_type': 'movie_3',
        },
      ]);
    }
    if (script.contains('__hkRunDeclarative("body&&.play-list')) {
      return _envelope(const [
        {
          'title': '第1集',
          'url': 'https://sel.example.com/play/1.html',
          'col_type': 'text_2',
        },
        {
          'title': '第2集',
          'url': 'https://sel.example.com/play/2.html',
          'col_type': 'text_2',
        },
      ]);
    }
    if (script.contains('__hkRunDeclarative("body&&.vod-list')) {
      return _envelope(const [
        {
          'title': '选择器片一',
          'pic': 'https://img.example.com/s1.jpg',
          'desc': '2025',
          'url': 'https://sel.example.com/v/1.html',
        },
      ]);
    }
    if (script.contains('__hkRunLinkDetail("')) {
      if (script.contains('vod/7')) {
        return _envelope(const [
          {
            'title': '正片',
            'url': 'https://cdn.example.com/link/7.m3u8',
            'col_type': 'text_2',
          },
        ]);
      }
      return _envelope(const []);
    }
    if (script.contains('__hkRunLinkPage("')) {
      return _envelope(const [
        {
          'title': '链接片一',
          'pic': 'https://img.example.com/l1.jpg',
          'url': 'https://link.example.com/vod/7.html',
          'col_type': 'movie_3',
        },
        {
          'title': '纯网页条目',
          'pic': '',
          'url': 'https://link.example.com/page/8.html',
          'col_type': 'movie_3',
        },
      ]);
    }
    if (script.contains('m.detail()')) {
      return _envelope(const [
        {
          'title': '小程序片一',
          'pic': 'https://img.example.com/m1.jpg',
          'desc': '全10集',
          'url': 'https://mini.example.com/detail/1',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {
          'title': '第1集',
          'url': 'https://cdn.example.com/m/1.m3u8',
          'col_type': 'text_2',
        },
      ]);
    }
    if (script.contains('m.home()') || script.contains('m.search()')) {
      return _envelope(const [
        {
          'title': '小程序片一',
          'pic': 'https://img.example.com/m1.jpg',
          'desc': '全10集',
          'url': 'https://mini.example.com/detail/1',
          'col_type': 'movie_3',
        },
      ]);
    }
    if (script.contains('var MY_URL = "hiker://empty##')) {
      return _envelope(const [
        {
          'title': '汤圆一号',
          'pic': 'https://img.example.com/t1.jpg',
          'desc': '全20集',
          'url': 'https://api.tangyuan.example/detail/1',
          'col_type': 'movie_3',
        },
      ]);
    }
    return _envelope(const []);
  }
}

HaikuoSiteContentClient _clientOf(String fixture, _FakeEval fake) {
  final program = HaikuoCodec.parseText(_read(fixture)).single;
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: fake.call,
    varsStore: HaikuoVarsStore(),
  );
}


/// 杏色吧型罐头执行器：首页回放 66 条混合输出（30 导航＋36 卡，
/// 与子页模块 renderHome 的真实产出同形），详情回放带播放页
/// 选集，播放页二次解析回放解出的直链。
class _XsbEval {
  _XsbEval(this.cats);

  final List<(String, String)> cats;
  final List<String> scripts = [];

  Map<String, dynamic> _envelope(List<dynamic> items) => {
    '__hkEnvelope': 1,
    'vars': <String, dynamic>{},
    'items': items,
  };

  List<dynamic> _cards(int count, int from) => [
    for (var i = 0; i < count; i++)
      {
        'title': '卡片${from + i}',
        'pic': 'https://img.example.com/x${from + i}.jpg',
        'desc': '2025',
        'url':
            'hiker://empty?vod_id=${from + i}#@rule=js:'
            '\$.require("xsb").detail("${from + i}")',
        'col_type': 'movie_3',
      },
  ];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    if (script.contains('__hkResolvePlayPage("https://xsb.example.com/play/')) {
      return _envelope(const [
        {
          'title': '正片',
          'url': 'https://cdn.example.com/xsb/1.m3u8',
          'col_type': 'text_2',
        },
      ]);
    }
    if (script.contains('var MY_URL = "hiker://empty?vod_id=')) {
      return _envelope(const [
        {
          'title': '卡片1',
          'pic': 'https://img.example.com/x1.jpg',
          'desc': '2025',
          'url': 'https://xsb.example.com/vod/1.html',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {
          'title': '第1集',
          'url': 'https://xsb.example.com/play/1-1.html',
          'col_type': 'text_2',
        },
      ]);
    }
    if (script.contains('var MY_URL = "hiker://empty##151##')) {
      return _envelope(_cards(3, 1));
    }
    // 首页/收割：30 导航条目＋36 卡片的混合输出。
    return _envelope([
      for (final c in cats)
        {
          'title': c.$2,
          'url': 'hiker://empty##${c.$1}##fypage',
          'col_type': 'scroll_button',
        },
      ..._cards(36, 1),
    ]);
  }
}

void main() {
  group('小汤圆型：分类层级＋筛选由规则数据驱动', () {
    test('一级/二级：路径写法拆父子，parentId/path 齐全', () async {
      final client = _clientOf('hiker_phase3_tangyuan.json', _FakeEval());
      final cats = await client.categories();
      final byId = {for (final c in cats) c.id: c};
      expect(byId.keys, containsAll(['duanju', 'duanju/dushi', 'manju/nixi']));
      expect(byId['duanju']!.name, '短剧');
      expect(byId['duanju']!.parentId, '');
      // 叶子自身名是末段；displayName 按壳既有口径显示完整路径。
      expect(byId['duanju/dushi']!.name, '都市');
      expect(byId['duanju/dushi']!.displayName, '短剧/都市');
      expect(byId['duanju/dushi']!.parentId, 'duanju');
      expect(byId['duanju/dushi']!.path, '短剧/都市');
      expect(byId['manju/nixi']!.parentId, 'manju');
    });

    test('筛选组：地区/年份/排序三组，首项全部', () {
      final client = _clientOf('hiker_phase3_tangyuan.json', _FakeEval());
      final groups = client.filterGroups('duanju/dushi');
      expect(groups.map((g) => g.key), ['area', 'year', 'sort']);
      expect(groups[0].options.first.name, '全部');
      expect(groups[0].options.map((o) => o.value),
          containsAll(['', 'dalu', 'gangtai', 'rihan']));
      expect(groups[2].options.map((o) => o.value),
          containsAll(['', 'new', 'hot']));
    });

    test('筛选回灌：MY_URL 分段序与 fy* 全局随选择变化', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_tangyuan.json', fake);
      final page = await client.catalogFiltered('duanju/dushi', 2, {
        'area': 'dalu',
        'year': '2025',
        'sort': 'hot',
      });
      expect(page.items.single.title, '汤圆一号');
      final script = fake.scripts.last;
      expect(script, contains('hiker://empty##duanju/dushi##2##hot##dalu##2025'));
      expect(script, contains('var fyarea = "dalu";'));
      expect(script, contains('var fyyear = "2025";'));
      expect(script, contains('var fysort = "hot";'));
      expect(script, contains('var fyclass = "duanju/dushi";'));
    });

    test('无筛选时排序缺省取规则首值（运行时口径）', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_tangyuan.json', fake);
      await client.catalog('duanju/yanqing', 1);
      expect(fake.scripts.last,
          contains('hiker://empty##duanju/yanqing##1##new'));
    });

    test('搜索与详情：五面齐全，lazy 起播解析', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_tangyuan.json', fake);
      final found = await client.search('汤圆');
      expect(found.single.title, '汤圆一号');
      final detail = await client.detail('https://api.tangyuan.example/detail/1');
      expect(detail.title, '汤圆一号');
      expect(detail.episodes, hasLength(2));
      final direct = await client.playSource(detail.episodes.first);
      expect(direct.url, 'https://cdn.example.com/t/1.m3u8');
      final lazy = await client.playSource(detail.episodes[1]);
      expect(lazy.url, 'https://cdn.example.com/t/2.m3u8');
    });
  });

  group('选择器链型：声明式驱动', () {
    test('目录走 __hkRunDeclarative、链原文进脚本', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_selector.json', fake);
      final page = await client.catalog('movie', 1);
      expect(page.items.single.title, '选择器片一');
      expect(fake.scripts.last, contains('__hkRunDeclarative'));
      expect(fake.scripts.last, contains('vod-list'));
    });

    test('详情走声明式 detail 模式，集列表成选集', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_selector.json', fake);
      final detail = await client.detail('https://sel.example.com/v/1.html');
      expect(detail.episodes, hasLength(2));
      expect(fake.scripts.last, contains('"detail"'));
    });
  });

  group('pages 小程序型：入口模块摊平', () {
    test('目录/搜索/详情都经 \$.require 入口页', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_pages.json', fake);
      final page = await client.catalog('all', 1);
      expect(page.items.single.title, '小程序片一');
      expect(fake.scripts.last, contains('__HK_PAGES'));
      expect(fake.scripts.last, contains(r"$.require("));
      expect(fake.scripts.last, contains('m.home()'));

      final found = await client.search('小程序');
      expect(found.single.title, '小程序片一');
      expect(fake.scripts.last, contains('m.search()'));

      final detail = await client.detail('https://mini.example.com/detail/1');
      expect(detail.episodes.single.title, '第1集');
      expect(fake.scripts.last, contains('m.detail()'));
    });
  });

  group('link 型：通用提取', () {
    test('目录走链接提取驱动', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_link.json', fake);
      final page = await client.catalog('all', 1);
      expect(page.items, hasLength(2));
      expect(fake.scripts.last, contains('__hkRunLinkPage'));
    });

    test('详情：页内找到直链出选集', () async {
      final client = _clientOf('hiker_phase3_link.json', _FakeEval());
      final detail = await client.detail('https://link.example.com/vod/7.html');
      expect(detail.episodes.single.videoId,
          'https://cdn.example.com/link/7.m3u8');
    });

    test('详情：找不到直链开页给中文说明（单项降级）', () async {
      final client = _clientOf('hiker_phase3_link.json', _FakeEval());
      final detail = await client.detail('https://link.example.com/page/8.html');
      expect(detail.episodes, isEmpty);
      expect(detail.synopsis, contains('没找到能直接播放的地址'));
    });

    test('详情：直链条目自身即一集，不跑脚本', () async {
      final fake = _FakeEval();
      final client = _clientOf('hiker_phase3_link.json', fake);
      final detail =
          await client.detail('https://cdn.example.com/live/1.m3u8');
      expect(detail.episodes.single.title, '正片');
      expect(fake.scripts, isEmpty);
    });
  });

  group('HGhubX：壳面打开、单项降级', () {
    test('分类出全部、目录与搜索回空、详情中文点名', () async {
      final hghubx = jsonEncode({
        'manifest': {
          'id': 'com.hghubx.huangguo.official',
          'name': '黄果短剧',
          'version': '1.2.1',
          'apiVersion': '1',
          'runtime': {'kind': 'quickjs', 'entry': 'inline'},
          'capabilities': {'home': true, 'search': true},
        },
        'code': 'module.exports = { home() { return {items: []}; } };',
      });
      final program = HaikuoCodec.parseText(hghubx).single;
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: _FakeEval().call,
        varsStore: HaikuoVarsStore(),
      );
      expect((await client.categories()).single.id, 'all');
      expect((await client.catalog('all', 1)).items, isEmpty);
      expect(await client.search('黄果'), isEmpty);
      await expectLater(
        client.detail('hghubx://detail/1'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('HGhubX'),
          ),
        ),
      );
    });
  });

  group('杏色吧型：防摊平＋播放页二次解析（自查批移交）', () {
    // 底账（自查批报告）：子页 CATS 30 分类＋首页 36 卡＝66，
    // DS 把两列摊平才有「66 部内容」。壳内口径：30 归分类条、
    // 36 归列表、永不相加。
    late List<(String, String)> cats;
    late _XsbEval fake;
    late HaikuoSiteContentClient client;

    setUp(() {
      final text = _read('hiker_phase3_xingseba.json');
      cats = [
        for (final m in RegExp(r"\{ id: '(\d+)', name: '([^']+)' \}")
            .allMatches(text))
          (m.group(1)!, m.group(2)!),
      ];
      fake = _XsbEval(cats);
      final program = HaikuoCodec.parseText(text).single;
      client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: fake.call,
        varsStore: HaikuoVarsStore(),
      );
    });

    test('分类 30 归分类条：模块内分类收割成壳分类', () async {
      expect(cats, hasLength(30));
      final got = await client.categories();
      expect(got, hasLength(30));
      expect(got.map((c) => c.id), cats.map((c) => c.$1));
      expect(got.map((c) => c.name), cats.map((c) => c.$2));
    });

    test('内容 36 归列表：目录不含任一分类名、永不相加成 66', () async {
      final page = await client.catalog('all', 1);
      expect(page.items, hasLength(36));
      final catNames = cats.map((c) => c.$2).toSet();
      expect(
        page.items.map((i) => i.title).toSet().intersection(catNames),
        isEmpty,
      );
      // 点分类真回灌：MY_URL 分段带上分类 id。
      final byCat = await client.catalog('151', 1);
      expect(byCat.items, isNotEmpty);
      expect(fake.scripts.last, contains('hiker://empty##151##1'));
    });

    test('播放页二次解析：选集是播放页网址也能播', () async {
      final page = await client.catalog('all', 1);
      final detail = await client.detail(page.items.first.id);
      expect(detail.episodes.single.title, '第1集');
      final source = await client.playSource(detail.episodes.single);
      expect(source.url, 'https://cdn.example.com/xsb/1.m3u8');
      expect(
        fake.scripts.last,
        contains(
          '__hkResolvePlayPage("https://xsb.example.com/play/1-1.html")',
        ),
      );
    });
  });
}
