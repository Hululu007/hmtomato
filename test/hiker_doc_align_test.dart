// 文档对齐批（2026-12-06）新增断言：消费层与官方海阔文档逐项
// 对齐后的行为——col_type 承接面与继承、text_center_1 选集、
// 多线路归属、尾旗标剥离、video:// 承接、播放头段后缀、播放
// JSON 数组头与字幕、searchFind '*' 回落、fyIndex 替换、@rule
// 声明式与全角还原、首页信封复用（分类提速）、组装全局补齐、
// 播放桥载荷承接。
//
// 本地化一处（与合并树原文不同，有据）：
// ① MY_NAME 断言取壳品牌名「鸿蒙番茄」（AndroidManifest
//    android:label），合并树原文 '魔蚁box' 严禁照抄。
// （原②「播放 JSON：headers 数组形态取主线头、subtitle 进 subs」
//    一则已随行 10 R3 落入恢复，见「播放取址对齐」组。）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_js_prelude.dart';
import 'package:fqapp/hiker/haikuo_play_bridge.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/services/drama_site_content.dart';

Map<String, dynamic> _envelope(List<dynamic> items) => {
  '__hkEnvelope': 1,
  'vars': <String, dynamic>{},
  'items': items,
};

class _Eval {
  _Eval(this.handler);

  final List<String> scripts = [];
  final Future<dynamic> Function(String script) handler;

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    return handler(script);
  }
}

HaikuoSiteContentClient _client(
  Map<String, dynamic> ruleMap,
  _Eval eval, {
  required String id,
  HaikuoVarsStore? varsStore,
}) {
  final program = HaikuoProgram(
    id: id,
    name: '对齐测试规则',
    rawJson: jsonEncode(ruleMap),
    url: '${ruleMap['url'] ?? ''}',
  );
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: eval.call,
    varsStore: varsStore ?? HaikuoVarsStore(),
  );
}

void main() {
  group('col_type 承接面与继承', () {
    test('文档内容型 col_type 不再被静默丢弃', () {
      final items = haikuoMapCatalogItems(
        [
          {
            'title': '甲',
            'url': 'https://a.example.com/1',
            'pic': 'https://i.example.com/1.jpg',
            'col_type': 'card_pic_2',
          },
          {
            'title': '乙',
            'url': 'https://a.example.com/2',
            'pic': 'https://i.example.com/2.jpg',
            'col_type': 'icon_4',
          },
          {
            'title': '丙',
            'url': 'https://a.example.com/3',
            'pic': 'https://i.example.com/3.jpg',
            'col_type': 'pic_3_square',
          },
          {
            'title': '丁',
            'url': 'https://a.example.com/4',
            'pic': 'https://i.example.com/4.jpg',
            'col_type': 'movie_3_marquee',
          },
          {
            'title': '戊',
            'url': 'https://a.example.com/5',
            'pic': 'https://i.example.com/5.jpg',
            'col_type': 'text_icon',
          },
          {
            'title': '己',
            'url': 'https://a.example.com/6',
            'col_type': 'scroll_button',
          },
        ],
        fromSearch: false,
      );
      expect(items.map((i) => i.title), ['甲', '乙', '丙', '丁', '戊']);
    });

    test('条目无 col_type 时按规则级 col_type 继承', () {
      final items = haikuoMapCatalogItems(
        [
          {
            'title': '无型卡',
            'url': 'https://a.example.com/9',
            'pic': 'https://i.example.com/9.jpg',
          },
        ],
        fromSearch: false,
        defaultColType: 'card_pic_2',
      );
      expect(items.single.title, '无型卡');
    });

    test('详情：detail_col_type 继承让无型头项成头、无型集靠播址成集', () {
      final detail = haikuoMapDetailItems(
        [
          {
            'title': '剧名',
            'pic': 'https://i.example.com/h.jpg',
            'url': 'https://a.example.com/d/1',
          },
          {'title': '第1集', 'url': 'https://cdn.example.com/1.m3u8'},
        ],
        fallbackId: 'x',
        fallbackTitle: '兜底',
        fallbackCover: '',
        defaultColType: 'movie_1_vertical_pic_blur',
      );
      expect(detail.title, '剧名');
      expect(detail.episodes.single.title, '第1集');
    });
  });

  group('详情选集与线路归属', () {
    test('text_center_1 带播放页址算选集；多线路集名带线路前缀', () {
      final detail = haikuoMapDetailItems(
        [
          {
            'title': '剧名',
            'pic': 'https://i.example.com/h.jpg',
            'url': 'https://a.example.com/d/1',
            'col_type': 'movie_1_vertical_pic_blur',
          },
          {'title': '高速线', 'col_type': 'text_1', 'url': ''},
          {
            'title': '第1集',
            'url': 'https://a.example.com/play/1.html',
            'col_type': 'text_center_1',
          },
          {'title': '备用线', 'col_type': 'text_1', 'url': ''},
          {
            'title': '第2集',
            'url': 'https://cdn.example.com/2.m3u8',
            'col_type': 'text_2',
          },
        ],
        fallbackId: 'x',
        fallbackTitle: '兜底',
        fallbackCover: '',
      );
      expect(detail.episodes.map((e) => e.title), ['高速线-第1集', '备用线-第2集']);
      expect(detail.extra['play_from'], '高速线\$\$\$备用线');
    });
  });

  group('尾旗标与图片收口', () {
    test('haikuoStripFlags 剥旗标与扩展名尾标', () {
      expect(
        haikuoStripFlags('https://cdn.example.com/v/1.m3u8#isVideo=true#'),
        'https://cdn.example.com/v/1.m3u8',
      );
      expect(
        haikuoStripFlags('https://i.example.com/a.jpg#.jpg#'),
        'https://i.example.com/a.jpg',
      );
    });

    test('haikuoIsMediaUrl 认 isVideo/ignoreVideo 语义', () {
      expect(haikuoIsMediaUrl('https://x.example.com/abc#isVideo=true#'), isTrue);
      expect(
        haikuoIsMediaUrl('https://x.example.com/1.m3u8#ignoreVideo=true#'),
        isFalse,
      );
    });

    test('封面址截断 @Referer= 等后缀并剥尾标', () {
      expect(
        haikuoItemPic({
          'pic': 'https://i.example.com/a.jpg@Referer=https://r.example.com/',
        }),
        'https://i.example.com/a.jpg',
      );
      expect(
        haikuoItemPic({'pic': 'https://i.example.com/b.png#.png#'}),
        'https://i.example.com/b.png',
      );
    });
  });

  group('播放取址对齐', () {
    final ruleMap = <String, dynamic>{
      'title': '播放测试',
      'url': 'https://p.example.com/',
      'find_rule': 'js:setResult([])',
    };

    test('#isVideo=true# 的无扩展名址直接出源且地址已剥旗标', () async {
      final eval = _Eval((_) async => _envelope(const []));
      final client = _client(ruleMap, eval, id: 'align-play-flag');
      final source = await client.playSource(
        const DramaSiteEpisode(
          videoId: 'https://cdn.example.com/play/abc#isVideo=true#',
          title: '第1集',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/play/abc');
      expect(eval.scripts, isEmpty, reason: '强制视频直链不该再跑脚本');
    });

    test('video:// 包装的播放页剥前缀后走二次解析', () async {
      final eval = _Eval((script) async {
        if (script.contains('__hkResolvePlayPage(')) {
          return _envelope(const [
            {'url': 'https://cdn.example.com/v/1.m3u8'},
          ]);
        }
        return _envelope(const []);
      });
      final client = _client(ruleMap, eval, id: 'align-play-video');
      final source = await client.playSource(
        const DramaSiteEpisode(
          videoId: 'video://https://site.example.com/play/1.html',
          title: '第1集',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/v/1.m3u8');
      expect(
        eval.scripts.single,
        contains('__hkResolvePlayPage("https://site.example.com/play/1.html")'),
      );
    });

    test('播放头段后缀 ;{...} 并入 headers、地址摘净', () async {
      final eval = _Eval((_) async => _envelope(const []));
      final client = _client(ruleMap, eval, id: 'align-play-suffix');
      final source = await client.playSource(
        const DramaSiteEpisode(
          videoId:
              'https://cdn.example.com/v/9.m3u8;{Cookie@aaa&&Referer@https://r.example.com}',
          title: '第1集',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/v/9.m3u8');
      expect(source.headers['Cookie'], 'aaa');
      expect(source.headers['Referer'], 'https://r.example.com');
    });

    test('播放 JSON：headers 数组形态取主线头、subtitle 进 subs', () async {
      final eval = _Eval((_) async => _envelope(const []));
      final client = _client(ruleMap, eval, id: 'align-play-json');
      final payload = jsonEncode({
        'urls': [
          'https://cdn.example.com/a.m3u8',
          'https://cdn.example.com/b.m3u8',
        ],
        'names': ['主线', '备线'],
        'headers': [
          {'Referer': 'https://r1.example.com/'},
          {'Referer': 'https://r2.example.com/'},
        ],
        'subtitle': 'https://cdn.example.com/sub.vtt',
      });
      final source = await client.playSource(
        DramaSiteEpisode(videoId: payload, title: '第1集', seriesId: 's'),
      );
      expect(source.url, 'https://cdn.example.com/a.m3u8');
      expect(source.headers['Referer'], 'https://r1.example.com/');
      expect(source.variants.single.name, '备线');
      expect(source.subs.single.url, 'https://cdn.example.com/sub.vtt');
      expect(source.subs.single.format, 'vtt');
    });
  });

  group('搜索与详情脚本对齐', () {
    test("searchFind 为 '*' 时回落 find_rule、不走声明式 '*'", () async {
      final eval = _Eval(
        (_) async => _envelope(const [
          {
            'title': '搜到一',
            'pic': 'https://i.example.com/s.jpg',
            'url': 'https://s.example.com/v/1.html',
            'col_type': 'movie_3',
          },
        ]),
      );
      final client = _client(
        {
          'title': '星号搜索',
          'url': 'https://s.example.com/',
          'find_rule': 'js:/*FINDMARK*/ setResult([])',
          'searchFind': '*',
          'search_url': 'https://s.example.com/search/**',
        },
        eval,
        id: 'align-search-star',
      );
      final found = await client.search('词');
      expect(found.single.title, '搜到一');
      expect(eval.scripts.single, contains('FINDMARK'));
      expect(eval.scripts.single, isNot(contains('__hkRunDeclarative("*"')));
    });

    test('fyIndex 按上级列表下标替换进详情脚本', () async {
      final eval = _Eval((script) async {
        if (script.contains('var MY_URL = "https://d.example.com/v/2.html"')) {
          return _envelope(const [
            {
              'title': '第二部',
              'pic': 'https://i.example.com/2.jpg',
              'url': 'https://d.example.com/v/2.html',
              'col_type': 'movie_1_vertical_pic_blur',
            },
            {
              'title': '第1集',
              'url': 'https://cdn.example.com/d2/1.m3u8',
              'col_type': 'text_2',
            },
          ]);
        }
        return _envelope(const [
          {
            'title': '第一部',
            'pic': 'https://i.example.com/1.jpg',
            'url': 'https://d.example.com/v/1.html',
            'col_type': 'movie_3',
          },
          {
            'title': '第二部',
            'pic': 'https://i.example.com/2.jpg',
            'url': 'https://d.example.com/v/2.html',
            'col_type': 'movie_3',
          },
          {
            'title': '第三部',
            'pic': 'https://i.example.com/3.jpg',
            'url': 'https://d.example.com/v/3.html',
            'col_type': 'movie_3',
          },
        ]);
      });
      final client = _client(
        {
          'title': '序号测试',
          'url': 'https://d.example.com/',
          'find_rule': 'js:setResult([])',
          'detail_find_rule': 'js:var idx = fyIndex; setResult([])',
        },
        eval,
        id: 'align-fyindex',
      );
      final page = await client.catalog('all', 1);
      expect(page.items, hasLength(3));
      final detail = await client.detail(page.items[1].id);
      expect(detail.episodes.single.title, '第1集');
      expect(eval.scripts.last, contains('var idx = 1;'));
    });

    test('@rule 选择器链走声明式、全角 ＆ 还原', () async {
      final eval = _Eval((script) async {
        if (script.contains('__hkRunDeclarative(')) {
          return _envelope(const [
            {
              'title': '链式详情',
              'pic': 'https://i.example.com/c.jpg',
              'url': 'https://d2.example.com/v/9.html',
              'col_type': 'movie_1_vertical_pic_blur',
            },
            {
              'title': '第1集',
              'url': 'https://cdn.example.com/c/1.m3u8',
              'col_type': 'text_2',
            },
          ]);
        }
        return _envelope(const []);
      });
      final client = _client(
        {
          'title': '链式规则',
          'url': 'https://d2.example.com/',
          'find_rule': 'js:setResult([])',
        },
        eval,
        id: 'align-atrule',
      );
      final detail = await client.detail(
        'https://d2.example.com/v/9.html@rule=\$.a&&\$.b&&Text＆',
      );
      expect(detail.episodes.single.title, '第1集');
      expect(eval.scripts.single, contains('__hkRunDeclarative('));
      expect(eval.scripts.single, contains('Text&'));
      expect(eval.scripts.single, isNot(contains('＆')));
    });
  });

  group('分类解析提速：首页信封复用', () {
    test('categories 收割与首屏 catalog 共用一跑、新实例命中静态缓存', () async {
      var runs = 0;
      final eval = _Eval((_) async {
        runs++;
        return _envelope(const [
          {
            'title': '分类一',
            'url': 'hiker://empty##c1##fypage',
            'col_type': 'scroll_button',
          },
          {
            'title': '分类二',
            'url': 'hiker://empty##c2##fypage',
            'col_type': 'scroll_button',
          },
          {
            'title': '卡片一',
            'pic': 'https://i.example.com/k.jpg',
            'url': 'https://h.example.com/v/1.html',
            'col_type': 'movie_3',
          },
        ]);
      });
      final ruleMap = <String, dynamic>{
        'title': '收割测试',
        'url': 'https://h.example.com/',
        'find_rule': 'js:setResult([])',
      };
      final sharedStore = HaikuoVarsStore();
      final client = _client(
        ruleMap,
        eval,
        id: 'align-harvest',
        varsStore: sharedStore,
      );
      final cats = await client.categories();
      expect(cats.map((c) => c.id), ['c1', 'c2']);
      final page = await client.catalog('all', 1);
      expect(page.items.single.title, '卡片一');
      expect(runs, 1, reason: '收割与首屏是同一跑，不许跑两遍首页脚本');
      // 工厂客户端按 programId 共享变量仓：同仓的新实例命中缓存。
      final client2 = _client(
        ruleMap,
        eval,
        id: 'align-harvest',
        varsStore: sharedStore,
      );
      final cats2 = await client2.categories();
      expect(cats2.map((c) => c.id), ['c1', 'c2']);
      expect(runs, 1, reason: '共享变量仓的新实例应命中跨实例缓存');
    });
  });

  group('组装全局与播放桥承接', () {
    test('组装脚本带 MY_HOME/MY_TYPE/MY_PARAMS/MY_NAME/UA 常量', () {
      final script = buildHaikuoEvalScript(
        cryptoFactorySource: '',
        vars: const {},
        myUrl: 'https://g.example.com/list?page=2',
        page: 2,
        cls: '',
        rule: const {},
        mainScript: 'setResult([])',
        type: 'detail',
        params: const {'id': '7'},
      );
      expect(script, contains('var MY_HOME = '));
      expect(script, contains('var MY_TYPE = "detail";'));
      expect(script, contains('var MY_PARAMS = {"id":"7"};'));
      expect(script, contains("var MY_NAME = '鸿蒙番茄';"));
      expect(script, contains('var MOBILE_UA = '));
      expect(script, contains('var PC_UA = '));
    });

    test('播放桥承接 extra.id/danmu/lyric/audioUrls', () {
      final request = haikuoPlayRequestFromPayload(
        {
          'title': '第1集',
          'series': '剧名',
          'url': 'https://cdn.example.com/1.m3u8',
          'extra': {'id': 'work-42'},
          'danmu': 'https://dm.example.com/1.xml',
          'lyric': 'https://dm.example.com/1.lrc',
          'audioUrls': ['https://cdn.example.com/a.mp3'],
        },
        fallbackTitle: '兜底',
      );
      expect(request.extraId, 'work-42');
      expect(request.danmuUrl, 'https://dm.example.com/1.xml');
      expect(request.lyricUrl, 'https://dm.example.com/1.lrc');
      expect(request.audioUrls, ['https://cdn.example.com/a.mp3']);
    });
  });
}
