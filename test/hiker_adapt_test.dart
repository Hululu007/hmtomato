// 适配批针对性测试：G1b 跨规则子页组装、G2 筛选四注入、
// G5 config 种子进组装、G11 动态解析旗标、G9 导入分流。
//
// G9 的真分页路走 sqflite 按路径开库，flutter test 环境没有
// databaseFactory（全仓既有约束），这里只验三件不依赖真开库
// 的事：dbReader 注入时 .db 字节路照常（行→规则重构后不
// 退）、importFile 对非 SQLite 文件走字节路、SQLite 文件头
// 在注入钩子在场时不误走分页路。分页路本身的峰值用真库台
// 架实测（报告附数字），真机随 12.31 验。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_js_prelude.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/hiker/haikuo_store.dart';

void main() {
  group('G2 组装：筛选四注入与跨规则页表', () {
    test('MY_CLASS_URL 等四名按当前选中值注入，__HK_XPAGES 随组装', () {
      final script = buildHaikuoEvalScript(
        cryptoFactorySource: '',
        vars: const {},
        myUrl: 'https://example.com/list',
        page: 1,
        cls: 'movie',
        rule: const {'title': '组装测试'},
        mainScript: 'setResult([]);',
        area: 'cn',
        year: '2024',
        sort: 'new',
        xpages: const {
          '模板·Q': {'auto': 'AUTO_CODE_MARK'},
        },
      );
      expect(script, contains('var MY_CLASS_URL = "movie";'));
      expect(script, contains('var MY_AREA_URL = "cn";'));
      expect(script, contains('var MY_YEAR_URL = "2024";'));
      expect(script, contains('var MY_SORT_URL = "new";'));
      expect(script, contains('AUTO_CODE_MARK'));
      expect(script, contains('__HK_XPAGES'));
    });
  });

  group('G5 组装：config 种子随 vars 进组装、收尾写回段在位', () {
    test('vars 里的 __hk_config__ 被带进脚本，prelude 有种子解码与写回', () {
      final script = buildHaikuoEvalScript(
        cryptoFactorySource: '',
        vars: const {
          '__hk_config__': '{"token":"abc123"}',
        },
        myUrl: 'https://example.com/',
        page: 1,
        cls: '',
        rule: const {'title': '配置测试'},
        mainScript: 'setResult([]);',
      );
      expect(script, contains('abc123'));
      // 种子解码（轮初灌 config）与收尾写回（__hk_config__ 回 vars）
      // 两段都在组装产物里。
      expect('__hk_config__'.allMatches(script).length, greaterThanOrEqualTo(3));
    });
  });

  group('G1b 客户端：跨规则引用触发 resolver 并注入组装', () {
    test('find_rule 引用 ?rule=模板·Q 时目标页代码进 __HK_XPAGES', () async {
      final program = HaikuoCodec.parseText(
        jsonEncode({
          'title': '跨页引用测试',
          'url': 'https://example.com/fyclass/fypage',
          'find_rule':
              "js: var m = \$.require('hiker://page/auto?rule=模板·Q'); setResult([]);",
          'class_name': '电影',
          'class_url': '1',
          'col_type': 'movie_3',
          'type': 'video',
        }),
      ).single;
      final scripts = <String>[];
      final asked = <String>[];
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async {
          scripts.add(script);
          return {'__hkEnvelope': 1, 'vars': <String, dynamic>{}, 'items': []};
        },
        varsStore: HaikuoVarsStore(),
        xpagesResolver: (title) async {
          asked.add(title);
          return {'auto': 'XPAGE_AUTO_CODE'};
        },
      );
      await client.catalog('1', 1);
      expect(asked, contains('模板·Q'));
      expect(scripts, isNotEmpty);
      expect(scripts.first, contains('XPAGE_AUTO_CODE'));
    });
  });

  group('G11 动态解析旗标', () {
    test('海阔客户端 dynamicPlayResolution 为真', () {
      final program = HaikuoCodec.parseText(
        jsonEncode({
          'title': '动态解析测试',
          'url': 'https://example.com/fyclass/fypage',
          'find_rule': 'js: setResult([]);',
          'class_name': '电影',
          'class_url': '1',
          'col_type': 'movie_3',
          'type': 'video',
        }),
      ).single;
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: (script, {int timeoutMs = 30000}) async =>
            {'__hkEnvelope': 1, 'vars': <String, dynamic>{}, 'items': []},
        varsStore: HaikuoVarsStore(),
      );
      expect(client.dynamicPlayResolution, isTrue);
    });
  });

  group('G9 导入分流（不依赖真开库的部分）', () {
    late Directory rootDir;
    setUp(() {
      rootDir = Directory.systemTemp.createTempSync('hiker_adapt_g9');
    });
    tearDown(() {
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    Map<String, dynamic> fakeRow(String title) => {
      'title': title,
      'url': 'https://example.com/',
      'find_rule': 'js: setResult([]);',
      'detail_find_rule': '',
      'sdetail_find_rule': '',
      'searchfind': '',
      'search_url': '',
      'prerule': '',
      'type': 'video',
    };

    test('dbReader 注入时 .db 字节路照常导入（行→规则重构后不退）', () async {
      final store = HaikuoStore(
        rootOverride: rootDir,
        dbReader: (bytes) async => [fakeRow('甲规则'), fakeRow('乙规则')],
      );
      final header = utf8.encode('SQLite format 3\x00');
      final result = await store.importBytes(header, origin: '测试');
      expect(result.total, 2);
      final stored = await store.list();
      expect(stored.map((e) => e.name), containsAll(['甲规则', '乙规则']));
    });

    test('importFile 对普通 JSON 文件走字节路导入', () async {
      final store = HaikuoStore(rootOverride: rootDir);
      final file = File('${rootDir.path}/rule.json')
        ..writeAsStringSync(
          jsonEncode({
            'title': '文件导入规则',
            'url': 'https://example.com/',
            'find_rule': 'js: setResult([]);',
            'type': 'video',
          }),
        );
      final result = await store.importFile(file);
      expect(result.total, 1);
      expect((await store.list()).single.name, '文件导入规则');
    });

    test('importFile 遇 SQLite 头但钩子在场时仍走字节路', () async {
      var readerUsed = false;
      final store = HaikuoStore(
        rootOverride: rootDir,
        dbReader: (bytes) async {
          readerUsed = true;
          return [fakeRow('钩子规则')];
        },
      );
      final file = File('${rootDir.path}/fake.db')
        ..writeAsBytesSync(utf8.encode('SQLite format 3\x00-payload'));
      final result = await store.importFile(file);
      expect(readerUsed, isTrue);
      expect(result.total, 1);
      expect((await store.list()).single.name, '钩子规则');
    });
  });
}
