// 二期壳内一体化：规则客户端五面（分类/目录/搜索/详情/播放）、
// 能力探针与兜底、同名原位替换、口令批量导入。
//
// 全部注入假执行器（按组装脚本里的 MY_URL 判别调用面、回放罐头
// 信封），不真连网、不碰真 QuickJS 桥。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_clipboard.dart';
import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';
import 'package:fqapp/services/drama_site_content.dart';

String _fixtureJson() =>
    File('test/fixtures/hiker_phase2_hongguo.json').readAsStringSync();

HaikuoProgram _fixtureProgram() =>
    HaikuoCodec.parseText(_fixtureJson()).single;

/// 罐头执行器：按组装脚本判别调用面。
/// - lazyCode 带 HKFIX_LAZY 标记 → 回 lazy 结果；
/// - MY_URL 是搜索址（关键词已代入）→ 搜索条目；
/// - MY_URL 是分段目录址（##分类##页）→ 目录条目；
/// - 其余（详情址）→ 详情条目。
class _FakeEval {
  final List<String> scripts = [];

  static const catalogItems = [
    {
      'title': '狂龙出山',
      'pic': 'https://img.example.com/p1.jpg',
      'desc': '更新至12集',
      'url': 'https://api.example.com/detail/1',
      'col_type': 'movie_3',
    },
    {
      'title': '凤归九霄',
      'pic': 'https://img.example.com/p2.jpg',
      'desc': '全24集',
      'url': 'https://api.example.com/detail/2',
      'col_type': 'movie_3',
    },
    {
      // 同 id 重复行：映射层去重，只出一卡。
      'title': '狂龙出山',
      'pic': 'https://img.example.com/p1.jpg',
      'desc': '重复行',
      'url': 'https://api.example.com/detail/1',
      'col_type': 'movie_3',
    },
    {
      // UI 行（筛选/分隔）不许成卡。
      'title': '筛选',
      'col_type': 'text_1',
      'url': 'hiker://empty##fyclass',
    },
    {'title': '', 'col_type': 'line', 'url': ''},
  ];

  static const searchItems = [
    {
      'title': '狂龙出山外传',
      'pic': 'https://img.example.com/p9.jpg',
      'desc': '全30集',
      'url': 'https://api.example.com/detail/9',
      'col_type': 'movie_3',
    },
  ];

  static const detailItems = [
    {
      'title': '狂龙出山',
      'pic': 'https://img.example.com/p1.jpg',
      'desc': '更新至12集',
      'url': 'https://api.example.com/detail/1',
      'col_type': 'movie_1_vertical_pic_blur',
    },
    {'title': '都市赘婿逆袭成龙。', 'col_type': 'rich_text'},
    {'title': '播放线路：云播', 'col_type': 'text_1', 'url': ''},
    {
      'title': '第1集',
      'url':
          'https://api.example.com/play/101@lazyRule=.js:'
          '(function(){/*HKFIX_LAZY*/return input;})()',
      'col_type': 'text_2',
    },
    {
      'title': '第2集',
      'url': 'https://cdn.example.com/v/2.m3u8',
      'col_type': 'text_2',
    },
    {'pic': 'https://img.example.com/s1.jpg', 'col_type': 'pic_1'},
  ];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    Map<String, dynamic> envelope(List<dynamic> items) => {
      '__hkEnvelope': 1,
      'vars': <String, dynamic>{},
      'items': items,
    };
    if (script.contains('HKFIX_LAZY')) {
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'lazy': 'https://cdn.example.com/play/1.m3u8',
      };
    }
    if (script.contains('/search/狂龙')) return envelope(searchItems);
    if (script.contains('##dushi##') || script.contains('##guzhuang##')) {
      return envelope(catalogItems);
    }
    return envelope(detailItems);
  }
}

HaikuoSiteContentClient _client(_FakeEval fake) {
  final program = _fixtureProgram();
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: fake.call,
    varsStore: HaikuoVarsStore(),
  );
}

void main() {
  group('零回落：全形态都进壳（探针已删）', () {
    test('红果式 JS 规则：形态判定为 JS 驱动型', () {
      final rule = HaikuoRuleData.tryParse(_fixtureProgram())!;
      expect(rule.findRuleIsJs, isTrue);
      expect(haikuoFormNote(_fixtureProgram()), contains('JS 驱动型'));
    });

    test('选择器链 find_rule：三期走声明式求值，不再挡回', () {
      final json = jsonDecode(_fixtureJson()) as Map<String, dynamic>;
      json['find_rule'] = r'$.list&&$.item';
      final program = HaikuoCodec.parseText(jsonEncode(json)).single;
      final rule = HaikuoRuleData.tryParse(program)!;
      expect(rule.findRuleIsSelector, isTrue);
      expect(haikuoFormNote(program), contains('选择器链'));
    });

    test('非影视类型：站点照常打开，只标形态', () {
      final json = jsonDecode(_fixtureJson()) as Map<String, dynamic>;
      json['type'] = 'novel';
      final program = HaikuoCodec.parseText(jsonEncode(json)).single;
      expect(haikuoFormNote(program), contains('非影视类型'));
    });

    test('pages 小程序型：入口页摊平为数据面', () {
      final rawJson = jsonEncode({
        'title': '小程序型',
        'type': 'video',
        'pages': [
          {'col_type': 'movie_3', 'path': 'home'},
        ],
      });
      final program = HaikuoProgram(
        id: HaikuoProgram.makeId('小程序型', rawJson),
        name: '小程序型',
        rawJson: rawJson,
      );
      final rule = HaikuoRuleData.tryParse(program)!;
      expect(rule.isPagesForm, isTrue);
      expect(haikuoFormNote(program), contains('小程序型'));
    });

    test('子页框架型：入口委托子页 → \$.require 本地子页执行', () {
      // 瓜子影视样本的形态：薄委托入口 + pages 子页引擎。
      final rawJson = jsonEncode({
        'title': '子页框架型',
        'type': 'video',
        'url': 'hiker://empty',
        'find_rule': r'js:$.require("gz").home()',
        'searchFind': r'js:$.require("gz").search()',
        'detail_find_rule': r'js:$.require("gz").detail()',
        'pages': jsonEncode([
          {
            'col_type': 'movie_3',
            'path': 'gz',
            'name': '引擎',
            'rule': r'$.exports = { home() { return 1; } }',
          },
          {'col_type': 'movie_3', 'path': 'uir', 'name': 'UI库', 'rule': ''},
        ]),
      });
      final program = HaikuoProgram(
        id: HaikuoProgram.makeId('子页框架型', rawJson),
        name: '子页框架型',
        rawJson: rawJson,
      );
      final rule = HaikuoRuleData.tryParse(program)!;
      expect(rule.pages.keys, containsAll(['gz', 'uir']));
      expect(haikuoFormNote(program), contains('子页框架'));
    });

    test('类型标记不标准：照常打开、不在选站处判死', () {
      final json = jsonDecode(_fixtureJson()) as Map<String, dynamic>;
      json['type'] = 'video-plus';
      final program = HaikuoCodec.parseText(jsonEncode(json)).single;
      expect(haikuoFormNote(program), contains('JS 驱动型'));
    });
  });

  group('瓜子影视真样本（技能包写法，报告 §13）', () {
    test('导入入列、三期出客户端、插件区可见', () async {
      final text = File(
        'test/fixtures/hiker_guazi_sample.json',
      ).readAsStringSync();
      final programs = HaikuoCodec.parseText(text);
      expect(programs, hasLength(1));
      final program = programs.single;
      expect(program.name, '瓜子影视');
      expect(haikuoFormNote(program), contains('子页框架'));

      final rootDir = await Directory.systemTemp.createTemp('hk2_guazi');
      addTearDown(() => rootDir.delete(recursive: true));
      final store = HaikuoStore(rootOverride: rootDir);
      final result = await store.addAll([program]);
      expect(result.added, hasLength(1));
      final entries = await hikerPluginZoneEntries(store: store);
      expect(entries.map((e) => e.name), contains('瓜子影视'));
      // 三期零回落：子页框架型也出客户端（入口经 $.require 本地
      // 子页执行），不再回 null 挡回运行页。
      expect(
        await haikuoClientForSiteId(hikerSiteIdOf(program), store: store),
        isNotNull,
      );
    });
  });

  group('规则客户端五面（假执行器回放）', () {
    test('分类：声明式分类原样出', () async {
      final client = _client(_FakeEval());
      final categories = await client.categories();
      expect(categories.map((c) => c.name), ['都市', '古装', '甜宠']);
      expect(categories.map((c) => c.id), ['dushi', 'guzhuang', 'tianchong']);
    });

    test('目录：卡片映射＋去重＋UI 行跳过，MY_URL 分段代入', () async {
      final fake = _FakeEval();
      final client = _client(fake);
      final page = await client.catalog('dushi', 1);
      expect(page.items.map((i) => i.title), ['狂龙出山', '凤归九霄']);
      expect(page.items.first.id, 'https://api.example.com/detail/1');
      expect(page.items.first.cover, 'https://img.example.com/p1.jpg');
      expect(page.items.first.remark, '更新至12集');
      expect(fake.scripts.single, contains('##dushi##1'));
      final page2 = await client.catalog('guzhuang', 2);
      expect(page2.items, hasLength(2));
      expect(fake.scripts.last, contains('##guzhuang##2'));
    });

    test('搜索：有结果且 id 带搜索来源前缀', () async {
      final fake = _FakeEval();
      final client = _client(fake);
      final results = await client.search('狂龙');
      expect(results, hasLength(1));
      expect(results.single.title, '狂龙出山外传');
      expect(results.single.id, '\u0002https://api.example.com/detail/9');
      expect(fake.scripts.single, contains('/search/狂龙'));
    });

    test('详情：头项/简介/线路/选集/剧照齐全', () async {
      final client = _client(_FakeEval());
      final detail = await client.detail('https://api.example.com/detail/1');
      expect(detail.title, '狂龙出山');
      expect(detail.cover, 'https://img.example.com/p1.jpg');
      expect(detail.synopsis, '都市赘婿逆袭成龙。');
      expect(detail.extra['play_from'], '云播');
      expect(detail.episodes.map((e) => e.title), ['第1集', '第2集']);
      expect(detail.stills, ['https://img.example.com/s1.jpg']);
    });

    test('播放：lazy 求值解析出直链；媒体直链不求值', () async {
      final fake = _FakeEval();
      final client = _client(fake);
      final detail = await client.detail('https://api.example.com/detail/1');
      final before = fake.scripts.length;
      final lazy = await client.playSource(detail.episodes[0]);
      expect(lazy.url, 'https://cdn.example.com/play/1.m3u8');
      expect(fake.scripts.length, before + 1);
      final direct = await client.playSource(detail.episodes[1]);
      expect(direct.url, 'https://cdn.example.com/v/2.m3u8');
      expect(fake.scripts.length, before + 1, reason: '直链不该再求值');
    });

    test('播放失败口径：toast 给中文原因；选择器 lazy 编译求值（G8）', () async {
      final fake = _FakeEval();
      final client = _client(fake);
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'toast://解析失败啦',
            title: 'x',
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('解析失败啦'),
          ),
        ),
      );
      // 选择器纯链 lazy（适配批 G8）：不再报「壳内暂不支持」，
      // 编译成 pd(fetch(input), <链>) 走同一条求值路；假执行器
      // 回不出地址时收口为中文「没有返回地址」。
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: r'https://api.example.com/p@lazyRule=.js:$.a&&$.b',
            title: 'x',
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('没有返回地址'),
          ),
        ),
      );
      expect(
        fake.scripts.any(
          (s) => s.contains('pd(fetch(input)') && s.contains(r'$.a&&$.b'),
        ),
        isTrue,
        reason: '选择器链应被编译成 pd(fetch(input), 链) 后送求值',
      );
    });
  });

  group('HGhubX 格式核查（报告 §12）', () {
    test('manifest＋code 结构：放宽先收、带标记、三期探针放行', () {
      // 「黄果短剧」样本的结构复制件：顶层 {schemaVersion,
      // manifest, code}。放宽定版后导入层先收进来（不再整条
      // 拒收），带 hghubX 格式标记；三期补齐宿主后，声明了
      // 影视能力的 HGhubX 探针放行（真运行验证见
      // hghubx_host_test.dart），不再给「暂不支持」说明。
      final hghubx = jsonEncode({
        'schemaVersion': 1,
        'manifest': {
          'schemaVersion': 1,
          'id': 'com.hghubx.huangguo.official',
          'name': '黄果短剧',
          'version': '1.2.1',
          'apiVersion': '1',
          'runtime': {'kind': 'quickjs', 'entry': 'inline'},
          'capabilities': {'home': true, 'search': true},
        },
        'code': 'module.exports = { home() { return {items: []}; } };',
      });
      final programs = HaikuoCodec.parseText(hghubx);
      expect(programs, hasLength(1));
      expect(programs.single.name, '黄果短剧');
      expect(programs.single.version, '1.2.1');
      expect(programs.single.ruleType, 'hghubX');
      expect(programs.single.script, contains('module.exports'));

      expect(haikuoFormNote(programs.single), contains('HGhubX'));

    });
  });

  group('站点 id 接线（仓库注入）', () {
    late Directory rootDir;
    late HaikuoStore store;

    setUp(() {
      rootDir = Directory.systemTemp.createTempSync('hiker_phase2');
      store = HaikuoStore(rootOverride: rootDir);
    });

    tearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    test('JS 规则：clientForSiteId 出客户端、壳内站名单含它', () async {
      final result = await store.importText(_fixtureJson());
      final siteId = hikerSiteIdOf(result.added.single);
      final client = await haikuoClientForSiteId(
        siteId,
        store: store,
        evalFn: _FakeEval().call,
      );
      expect(client, isNotNull);
      expect(await client!.categories(), hasLength(3));
      expect(await hikerShellSiteIds(store: store), contains(siteId));
      expect(await isHikerShellSiteId(siteId, store: store), isTrue);
    });

    test('选择器链规则：三期同样出客户端、名单含它', () async {
      final json = jsonDecode(_fixtureJson()) as Map<String, dynamic>;
      json['title'] = '选择器站';
      json['find_rule'] = r'$.list&&$.item';
      final result = await store.importText(jsonEncode(json));
      final siteId = hikerSiteIdOf(result.added.single);
      expect(
        await haikuoClientForSiteId(siteId, store: store),
        isNotNull,
      );
      expect(await hikerShellSiteIds(store: store), contains(siteId));
      expect(await isHikerShellSiteId(siteId, store: store), isTrue);
    });
  });

  group('同名原位替换（仓库口径）', () {
    late Directory rootDir;
    late HaikuoStore store;

    setUp(() {
      rootDir = Directory.systemTemp.createTempSync('hiker_replace');
      store = HaikuoStore(rootOverride: rootDir);
    });

    tearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    HaikuoProgram prog(String name, String body, DateTime at) =>
        HaikuoProgram(
          id: HaikuoProgram.makeId(name, body),
          name: name,
          script: body,
          rawJson: body,
          importedAt: at,
        );

    test('同名新版：条目数不变、内容换新、位置与 id 不变、提示出现', () async {
      final t0 = DateTime(2026, 12, 1, 10);
      final t1 = DateTime(2026, 12, 2, 10);
      final t2 = DateTime(2026, 12, 3, 10);
      final v1 = prog('同名站', 'body-v1', t0);
      await store.addAll([v1]);
      await store.addAll([prog('另一站', 'body-z', t1)]);
      var list = await store.list();
      expect(list.map((p) => p.name), ['另一站', '同名站']);

      final result = await store.addAll([prog('同名站', 'body-v2', t2)]);
      expect(result.replacedNames, ['同名站']);
      expect(result.replaceNotice, '已替换同名规则 同名站');

      list = await store.list();
      expect(list, hasLength(2), reason: '不许并存两个同名条目');
      expect(list.map((p) => p.name), ['另一站', '同名站'], reason: '原位不跳位');
      final replaced = list.last;
      expect(replaced.id, v1.id, reason: '挂回旧 id，登记保持同一条');
      expect(replaced.script, 'body-v2', reason: '内容整体换新');
      expect(replaced.importedAt, t0, reason: '保住旧 importedAt 才不跳位');
    });

    test('同 id 重复导入：只更新不堆叠、位置不变', () async {
      final t0 = DateTime(2026, 12, 1, 10);
      final t1 = DateTime(2026, 12, 2, 10);
      final v1 = prog('甲站', 'body-a', t0);
      await store.addAll([v1]);
      await store.addAll([prog('乙站', 'body-b', t1)]);
      final result = await store.addAll([prog('甲站', 'body-a', t1)]);
      expect(result.updated, hasLength(1));
      expect(result.replacedNames, isEmpty, reason: '同 id 更新不算同名替换');
      final list = await store.list();
      expect(list.map((p) => p.name), ['乙站', '甲站']);
      expect(list.last.importedAt, t0);
    });
  });

  group('口令批量导入', () {
    late Directory rootDir;
    late HaikuoStore store;

    setUp(() {
      rootDir = Directory.systemTemp.createTempSync('hiker_batch');
      store = HaikuoStore(rootOverride: rootDir);
    });

    tearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    String ruleJson(String title, {String marker = ''}) => jsonEncode({
      'title': title,
      'type': 'video',
      'url': 'hiker://empty##fyclass##fypage',
      'col_type': 'movie_3',
      'find_rule': 'js:\n/*$marker*/\nsetResult([]);',
    });

    String shareCode(String title, {String marker = ''}) {
      final programs = HaikuoCodec.parseText(
        ruleJson(title, marker: marker),
      );
      return HaikuoCodec.buildShareCode(programs.single);
    }

    test('成段文本识别条数与段头名字', () {
      final text =
          '小程序：甲站\n${shareCode('规则甲')}\n'
          '小程序：乙站\n${shareCode('规则乙')}';
      final candidates = HaikuoClipboardScan.extract(text);
      expect(candidates, hasLength(2));
      expect(candidates.map((c) => c.label), ['甲站', '乙站']);
    });

    test('批量全导：逐条成功、汇总列名', () async {
      final text =
          '小程序：甲站\n${shareCode('规则甲')}\n'
          '小程序：乙站\n${shareCode('规则乙')}';
      final candidates = HaikuoClipboardScan.extract(text);
      final report = await importHaikuoCandidates(
        store,
        candidates,
        origin: '口令',
      );
      expect(report.successCount, 2);
      expect(report.failures, isEmpty);
      expect(report.successNames, ['规则甲', '规则乙']);
      expect(report.summaryText, contains('成功导入 2 条'));
      expect(report.summaryText, contains('规则甲'));
      expect(await store.list(), hasLength(2));
    });

    test('批量内同名：后者胜出，只剩一条且是新版', () async {
      final text =
          '小程序：同名站\n${shareCode('同名站', marker: 'V1')}\n'
          '小程序：同名站\n${shareCode('同名站', marker: 'V2')}';
      final candidates = HaikuoClipboardScan.extract(text);
      expect(candidates, hasLength(2));
      final report = await importHaikuoCandidates(
        store,
        candidates,
        origin: '口令',
      );
      expect(report.successCount, 2);
      expect(report.replacedNames, ['同名站']);
      final list = await store.list();
      expect(list, hasLength(1));
      expect(list.single.rawJson, contains('V2'));
      expect(report.summaryText, contains('已替换同名规则 同名站'));
    });

    test('大批量 50 条成段：不设上限、全导全入列', () async {
      final buffer = StringBuffer();
      for (var i = 1; i <= 50; i++) {
        final name = '批量站${i.toString().padLeft(2, '0')}';
        buffer
          ..writeln('小程序：$name')
          ..writeln(shareCode(name));
      }
      final candidates = HaikuoClipboardScan.extract(buffer.toString());
      expect(candidates, hasLength(50), reason: '识别不许有条数上限');
      final report = await importHaikuoCandidates(
        store,
        candidates,
        origin: '口令',
      );
      expect(report.successCount, 50);
      expect(report.failures, isEmpty);
      expect(await store.list(), hasLength(50));
    });

    test('部分失败不挡其余条目，汇总如实列名＋原因', () async {
      final badYen =
          '海阔视界小程序￥home_rule￥aGVsbG8gd29ybGQhISEhISEhISEh￥'; // 载荷解出来不是规则
      final text =
          '小程序：好站\n${shareCode('好站规则')}\n'
          '小程序：坏站\n$badYen\n'
          '小程序：云五站\n云5oooole/abcd1234';
      final candidates = HaikuoClipboardScan.extract(text);
      expect(candidates, hasLength(3));
      final report = await importHaikuoCandidates(
        store,
        candidates,
        origin: '口令',
      );
      expect(report.successCount, 1);
      expect(report.successNames, ['好站规则']);
      expect(report.failures, hasLength(2));
      final failureText = report.failures
          .map((f) => '${f.label} ${f.failure}')
          .join(' ');
      expect(failureText, contains('坏站'));
      expect(failureText, contains('云五站'));
      expect(failureText, contains('云剪贴板5'), reason: '云5 原因要如实列出');
      expect(report.summaryText, contains('失败 2 条'));
      final list = await store.list();
      expect(list.map((p) => p.name), ['好站规则']);
    });
  });
}
