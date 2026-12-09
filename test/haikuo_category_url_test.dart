// 海阔分类列表同数据修复（2026-12-09 用户报障）：
// 模板型 url（路径带 fyclass/fypage）以前被挂 ##分类##页 尾巴，
// 声明链 fetch(MY_URL) 把尾巴发给服务器，站方回首页，
// 每分类列表都一样。官方语义：模板整条代入即 MY_URL。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_js_prelude.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

HaikuoRuleData _rule(Map<String, dynamic> map) {
  final program = HaikuoCodec.parseText(jsonEncode(map)).single;
  return HaikuoRuleData.tryParse(program)!;
}

void main() {
  group('分类地址模板代入', () {
    test('路径模板 url：两分类 MY_URL 不同且无 ## 尾巴', () {
      final rule = _rule({
        'title': '模板站',
        'type': 'video',
        'url': 'https://site.example.com/list/fyclass/fypage.html',
        'class_name': '电影&电视剧',
        'class_url': 'dianying&dianshiju',
        'find_rule': '.list&&a&&Text;a&&href',
      });
      final a = haikuoCatalogUrl(rule, 'dianying', 1);
      final b = haikuoCatalogUrl(rule, 'dianshiju', 2);
      expect(a, 'https://site.example.com/list/dianying/1.html');
      expect(b, 'https://site.example.com/list/dianshiju/2.html');
      expect(a.contains('##'), isFalse);
    });

    test('查询模板 url：fyclass/fypage 代入', () {
      final rule = _rule({
        'title': '查询站',
        'type': 'video',
        'url': 'https://site.example.com/vod/?type=fyclass&page=fypage',
        'class_name': '动作&喜剧',
        'class_url': '1&2',
        'find_rule': 'js:setResult([]);',
      });
      expect(
        haikuoCatalogUrl(rule, '2', 3),
        'https://site.example.com/vod/?type=2&page=3',
      );
    });

    test('hiker://empty 分段模板：代入后仍是分段形态', () {
      final rule = _rule({
        'title': '分段站',
        'type': 'video',
        'url': 'hiker://empty##fyclass##fypage',
        'class_name': '都市&古装',
        'class_url': 'dushi&guzhuang',
        'find_rule': 'js:setResult([]);',
      });
      expect(
        haikuoCatalogUrl(rule, 'guzhuang', 2),
        'hiker://empty##guzhuang##2',
      );
    });

    test('无占位普通 url：仍挂分段尾巴给 JS 脚本自取', () {
      final rule = _rule({
        'title': '普通站',
        'type': 'video',
        'url': 'https://site.example.com/',
        'class_name': '都市&古装',
        'class_url': 'dushi&guzhuang',
        'find_rule': 'js:setResult([]);',
      });
      expect(
        haikuoCatalogUrl(rule, 'dushi', 1),
        'https://site.example.com/##dushi##1',
      );
    });
  });

  group('客户端两分类不同数据', () {
    test('声明链规则切分类：组装脚本 MY_URL 随分类变', () async {
      final scripts = <String>[];
      Future<dynamic> fake(String script, {int timeoutMs = 30000}) async {
        scripts.add(script);
        final isMovie = script.contains('/list/dianying/');
        return {
          '__hkEnvelope': 1,
          'vars': <String, dynamic>{},
          'items': [
            {
              'title': isMovie ? '电影甲' : '剧集乙',
              'url': 'https://site.example.com/detail/${isMovie ? 1 : 2}',
              'col_type': 'movie_3',
            },
          ],
        };
      }

      final program = HaikuoCodec.parseText(
        jsonEncode({
          'title': '模板站',
          'type': 'video',
          'url': 'https://site.example.com/list/fyclass/fypage.html',
          'class_name': '电影&电视剧',
          'class_url': 'dianying&dianshiju',
          'find_rule': '.list&&a&&Text;a&&href',
        }),
      ).single;
      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: fake,
        varsStore: HaikuoVarsStore(),
      );
      final a = await client.catalog('dianying', 1);
      final b = await client.catalog('dianshiju', 1);
      expect(a.items.single.title, '电影甲');
      expect(b.items.single.title, '剧集乙');
      expect(scripts[0], contains('/list/dianying/1.html'));
      expect(scripts[1], contains('/list/dianshiju/1.html'));
      expect(scripts[0].contains('##dianying##'), isFalse);
    });
  });

  group('垫片 fetch 地址', () {
    test('http 地址 ## 分段尾巴在 fetch 前剥掉', () {
      final prelude = buildHaikuoEvalScript(
        cryptoFactorySource: '',
        vars: const {},
        myUrl: 'https://site.example.com/list/dianying/1.html',
        page: 1,
        cls: 'dianying',
        keyword: '',
        rule: const {},
        ua: '',
        preRule: '',
        mainScript: '',
        lazyCode: '',
        lazyInput: '',
        pages: const {},
        area: '',
        year: '',
        sort: '',
      );
      expect(prelude, contains("out.indexOf('##')"));
    });
  });
}
