// 同病自查（2026-12-05）：DS 线真机实报海阔规则「杏色吧」两症状——
// ① 分类串进视频列表（分类名当视频卡片、页头计 66 部）；
// ② 点开报「解析 ID 失败」且错误面带英文原文前缀「Error:」。
// 本文件拿同一条规则（真规则结构复制件）＋等价声明式形态夹具
// 走我方现行消费链 HaikuoSiteContentClient，逐项留证据。
//
// 真规则底账（2026-12-05 经云 6 口令 eba1xeecsopqdeku 取回原文
// 解码）：杏色吧是 pages 子页框架型——顶层 class_name/class_url
// 全空、find_rule = js:$.require("xsb").home()，分类表（30 个：
// 日韩无码/国产主播/成人动漫/制服诱惑/AV明星…）只活在子页模块
// 的 CATS 数组里，home() 把 {cats, items} 交给 UI 库 renderHome
// 分开渲染；首页卡片 slice(0, 36)。30 分类＋36 卡片＝66——与 DS
// 实报「66 部内容」严丝合缝（DS 侧把 cats 与 items 摊平成一列）。
// 夹具 fixture 是结构复制件（CATS 摘录 8 个、模块逻辑缩写），
// 形态与原文一致。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';
import 'package:fqapp/services/drama_site_content.dart';

String _xingsebaJson() =>
    File('test/fixtures/hiker_xingseba_sample.json').readAsStringSync();

HaikuoProgram _xingsebaProgram() =>
    HaikuoCodec.parseText(_xingsebaJson()).single;

/// 等价声明式形态：分类走 class_name/class_url 声明，find_rule
/// 的 setResult 一次吐「导航项＋视频卡片」混合列表（海阔首页
/// 规则的常见写法），逐个导航项换不同形态，看哪些漏进网格。
class _MixedEval {
  static const mixedItems = [
    // 导航项形态一：带 UI 型 col_type（text_3）。
    {
      'title': '日韩无码',
      'url': 'https://xsb.example.com/index.php/vod/type/id/152.html',
      'col_type': 'text_3',
    },
    // 导航项形态二：带 UI 型 col_type（scroll_button）。
    {
      'title': '国产主播',
      'url': 'https://xsb.example.com/index.php/vod/type/id/153.html',
      'col_type': 'scroll_button',
    },
    // 导航项形态三：无 col_type、站内分段址。
    {'title': '成人动漫', 'url': 'hiker://empty##成人动漫##1'},
    // 导航项形态四：无 col_type、无封面、http 分类页址。
    {
      'title': '制服诱惑',
      'url': 'https://xsb.example.com/index.php/vod/type/id/160.html',
    },
    // 导航项形态五：无 col_type、封面空串、http 分类页址。
    {
      'title': 'AV明星',
      'url': 'https://xsb.example.com/index.php/vod/type/id/162.html',
      'pic': '',
    },
    // 真卡片一：标准 movie_3。
    {
      'title': '真卡片甲',
      'pic': 'https://img.example.com/a.jpg',
      'url': 'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      'col_type': 'movie_3',
    },
    // 真卡片二：无 col_type（杏色吧 _cards 的实际形态：url 是
    // hiker://empty?vod_id=…#@rule= 详情入口）。
    {
      'title': '真卡片乙',
      'pic': 'https://img.example.com/b.jpg',
      'url':
          'hiker://empty?vod_id=1002immersiveTheme#@rule=js:'
          '\$.require("xsb").detail("1002")',
    },
  ];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    return {
      '__hkEnvelope': 1,
      'vars': <String, dynamic>{},
      'items': mixedItems,
    };
  }
}

HaikuoProgram _declarativeProgram() {
  final rawJson = jsonEncode({
    'title': '等价声明式站',
    'type': 'video',
    'url': 'hiker://empty',
    'col_type': 'movie_3',
    'class_name': '首页&日韩无码&国产主播&成人动漫&制服诱惑&AV明星',
    'class_url': 'home&152&153&155&160&162',
    'find_rule': 'js:setResult([]);',
    'detail_find_rule': 'js:setResult([]);',
    'search_url': 'hiker://empty?wd=**',
  });
  return HaikuoProgram(
    id: HaikuoProgram.makeId('等价声明式站', rawJson),
    name: '等价声明式站',
    rawJson: rawJson,
  );
}

HaikuoSiteContentClient _mixedClient() {
  final program = _declarativeProgram();
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: _MixedEval().call,
    varsStore: HaikuoVarsStore(),
  );
}

/// 详情/播放形态执行器：详情址回详情条目（正片＝播放页地址、
/// 备用＝lazy、末集＝媒体直链，杏色吧 detail() 的等价形态）；
/// lazy 标记回解析结果；其余（目录）回混合条目。
class _DetailEval {
  int calls = 0;

  static const detailItems = [
    {
      'title': '真视频甲',
      'pic': 'https://img.example.com/poster.jpg',
      'url': 'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      'col_type': 'movie_1_vertical_pic_blur',
    },
    {'title': '播放线路：默认', 'col_type': 'text_1', 'url': ''},
    {
      'title': '正片',
      'url':
          'https://xsb.example.com/index.php/vod/play/id/1001/sid/1/nid/1.html',
      'col_type': 'text_2',
    },
    {
      'title': '备用集',
      'url':
          'https://xsb.example.com/play/1001@lazyRule=.js:'
          '(function(){/*HKFIX_LAZY*/return input;})()',
      'col_type': 'text_2',
    },
    {
      'title': '直链集',
      'url': 'https://cdn.example.com/v/1001.m3u8',
      'col_type': 'text_2',
    },
  ];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    calls++;
    Map<String, dynamic> envelope(List<dynamic> items) => {
      '__hkEnvelope': 1,
      'vars': <String, dynamic>{},
      'items': items,
    };
    if (script.contains('HKFIX_LAZY')) {
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'lazy': 'https://cdn.example.com/play/1001.m3u8',
      };
    }
    if (script.contains('vod/detail/id/1001')) return envelope(detailItems);
    return envelope(_MixedEval.mixedItems);
  }
}

HaikuoSiteContentClient _detailClient(_DetailEval eval) {
  final program = _declarativeProgram();
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: eval.call,
    varsStore: HaikuoVarsStore(),
  );
}

void main() {
  group('真规则「杏色吧」走现行消费链', () {
    test('解析入列：名字/形态对得上原文', () {
      final program = _xingsebaProgram();
      expect(program.name, '杏色吧');
      final rule = HaikuoRuleData.tryParse(program)!;
      expect(rule.findRule, contains('\$.require("xsb").home()'));
      expect(rule.classes, isEmpty, reason: '顶层 class_name/class_url 全空');
    });

    test('形态说明：pages 子页框架——三期零回落起进壳原生打开、不回落运行页', () {
      expect(haikuoFormNote(_xingsebaProgram()), contains('子页框架'));
    });

    test('仓库工厂：三期零回落——clientFor 出客户端（子页框架也进壳）', () async {
      final rootDir = await Directory.systemTemp.createTemp('hk_samecheck');
      addTearDown(() => rootDir.delete(recursive: true));
      final store = HaikuoStore(rootOverride: rootDir);
      final result = await store.addAll([_xingsebaProgram()]);
      expect(result.added, hasLength(1));
      final siteId = hikerSiteIdOf(result.added.single);
      final client = await haikuoClientForSiteId(siteId, store: store);
      expect(client, isNotNull);
      expect(client, isA<HaikuoSiteContentClient>());
    });
  });

  group('等价声明式形态：分类会不会串进视频列表', () {
    test('分类面与内容面分开：categories 只出声明分类', () async {
      final client = _mixedClient();
      final categories = await client.categories();
      expect(categories.map((c) => c.name), [
        '首页',
        '日韩无码',
        '国产主播',
        '成人动漫',
        '制服诱惑',
        'AV明星',
      ]);
    });

    test('目录映射：五种导航形态逐个验，两张真卡片必须都在', () async {
      final client = _mixedClient();
      final page = await client.catalog('all', 1);
      final titles = page.items.map((i) => i.title).toList();
      // 真卡片不许误杀（形态二无 col_type 是杏色吧卡片的真实形态）。
      expect(titles, contains('真卡片甲'));
      expect(titles, contains('真卡片乙'));
      // 带 UI 型 col_type 的导航项不许成卡。
      expect(titles, isNot(contains('日韩无码')));
      expect(titles, isNot(contains('国产主播')));
      // 站内分段址导航项不许成卡。
      expect(titles, isNot(contains('成人动漫')));
      // 无 col_type＋http 分类页址的导航项：本条断言记录实测结论，
      // 漏了就是本批要修的病灶（见报告）。
      expect(
        titles,
        isNot(contains('制服诱惑')),
        reason: '无 col_type 的分类页条目不许冒充视频卡片',
      );
      expect(
        titles,
        isNot(contains('AV明星')),
        reason: '无 col_type 的分类页条目不许冒充视频卡片',
      );
      expect(page.items, hasLength(2), reason: '只许两张真卡片进网格');
    });
  });

  group('详情 id 解析与错误面', () {
    test('分段址当 id 点开：中文原因、无英文原文', () async {
      final client = _mixedClient();
      Object? error;
      try {
        await client.detail('hiker://empty##日韩无码##1');
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      final message = (error as StateError).message;
      expect(message, '这条内容没有详情页');
      expect(message, isNot(contains('Error')));
    });

    test('详情脚本回空：中文原因报空、不冒充详情', () async {
      // 详情脚本只回一行标题行（无选集、无详情头）：映射层解读
      // 不出任何详情形态时必须如实报空，不许拼一个假详情出来。
      final program = _declarativeProgram();
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async => {
          '__hkEnvelope': 1,
          'vars': <String, dynamic>{},
          'items': [
            {'title': '播放线路：默认', 'col_type': 'text_1', 'url': ''},
          ],
        },
        varsStore: HaikuoVarsStore(),
      );
      Object? error;
      try {
        await client.detail(
          'https://xsb.example.com/index.php/vod/type/id/160.html',
        );
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      final message = (error as StateError).message;
      expect(message, contains('没有返回详情数据'));
      expect(message, isNot(contains('Error')));
      expect(message, isNot(contains('Bad state')));
    });

    test('执行器抛英文 JS 异常：客户端收敛成中文 StateError', () async {
      final program = _declarativeProgram();
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async =>
            throw Exception('TypeError: \$.require is not a function'),
        varsStore: HaikuoVarsStore(),
      );
      Object? error;
      try {
        await client.catalog('all', 1);
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      final message = (error as StateError).message;
      expect(message, isNot(contains('TypeError')));
      expect(message, isNot(contains('Error:')));
      expect(RegExp(r'[\u4e00-\u9fff]').hasMatch(message), isTrue);
    });

    test('相关推荐：与目录同源——分类名不许躺进推荐位', () async {
      // 详情页两路推荐（relatedLoader 的 loadSiteRelatedItems 与
      // homeRelatedLoader）最终都吃 client.catalog：海阔详情
      // extra 没有 category/tags，loadSiteRelatedItems 直接退
      // 首页兜底——目录漏什么，推荐就漏什么，同根同验。
      final eval = _DetailEval();
      final client = _detailClient(eval);
      final detail = await client.detail(
        'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      );
      final related = await loadSiteRelatedItems(
        client,
        detail,
        // 自身 id 用一个不在目录里的（详情夹具址与卡片甲同址，
        // pick 会把同 id 的当本片排除，与本断言无关）。
        'https://xsb.example.com/index.php/vod/detail/id/9999.html',
      );
      final titles = related.map((i) => i.title).toList();
      for (final cat in ['首页', '日韩无码', '国产主播', '成人动漫', '制服诱惑', 'AV明星']) {
        expect(titles, isNot(contains(cat)), reason: '分类名不许进相关推荐');
      }
      expect(titles, contains('真卡片甲'));
      expect(titles, contains('真卡片乙'));
    });
  });

  group('播放取址：解析不出 vs 解析出播不了要分清', () {
    test('详情形态：正片/备用/直链三集齐、线路名进 play_from', () async {
      final client = _detailClient(_DetailEval());
      final detail = await client.detail(
        'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      );
      expect(detail.episodes.map((e) => e.title), ['正片', '备用集', '直链集']);
      expect(detail.extra['play_from'], '默认');
    });

    test('正片是播放页地址：二次解析到深度上限仍解不出——中文 StateError，不许冒充播放源', () async {
      final client = _detailClient(_DetailEval());
      final detail = await client.detail(
        'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      );
      Object? error;
      try {
        await client.playSource(detail.episodes[0]);
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      // 三期起播放页网址先走二次解析（抓 player_aaaa/直链）；本夹具
      // 的假回包每轮都指回播放页，解析到深度上限放弃——仍是中文
      // StateError、仍不把网页冒充播放源（二期「直接报空」口径翻转）。
      expect((error as StateError).message, '解析跳转太深，放弃');
    });

    test('备用集 lazy 解析出 m3u8 直链（真地址）', () async {
      final client = _detailClient(_DetailEval());
      final detail = await client.detail(
        'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      );
      final source = await client.playSource(detail.episodes[1]);
      expect(source.url, 'https://cdn.example.com/play/1001.m3u8');
    });

    test('直链集不经求值直接出源', () async {
      final eval = _DetailEval();
      final client = _detailClient(eval);
      final detail = await client.detail(
        'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      );
      final before = eval.calls;
      final source = await client.playSource(detail.episodes[2]);
      expect(source.url, 'https://cdn.example.com/v/1001.m3u8');
      expect(eval.calls, before, reason: '媒体直链不该再跑脚本');
    });

    test('lazy 解析回的还是网页地址：不许把网页交给播放器', () async {
      final program = _declarativeProgram();
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async => {
          '__hkEnvelope': 1,
          'vars': <String, dynamic>{},
          'lazy':
              'https://xsb.example.com/index.php/vod/play/id/1001/sid/1/nid/1.html',
        },
        varsStore: HaikuoVarsStore(),
      );
      Object? error;
      try {
        await client.playSource(
          const DramaSiteEpisode(
            videoId:
                'https://xsb.example.com/play/1001@lazyRule=.js:return input;',
            title: '正片',
          ),
        );
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      // 三期起 lazy 解回网页地址不再直接报空：转进播放页二次解析，
      // 页里没有 player_aaaa 也没有媒体直链才给中文错——仍不把
      // 网页交给播放器。
      expect((error as StateError).message, '该集的播放页里没找到能播的地址');
    });
  });

  group('错误面（续）', () {
    test('执行器抛纯英文杂错：只回通用中文句', () async {
      final program = _declarativeProgram();
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async =>
            throw Exception('some pure english boom'),
        varsStore: HaikuoVarsStore(),
      );
      Object? error;
      try {
        await client.catalog('all', 1);
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      expect((error as StateError).message, '规则执行失败，请稍后重试');
    });
  });
}
