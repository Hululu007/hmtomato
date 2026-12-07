import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/hiker/haikuo_store.dart';

/// 造一条 pages 型规则：pages 里放哪几页由调用方给。
HaikuoRuleData rule(List<Map<String, String>> pages) {
  final rawJson = jsonEncode({
    'title': '多页测试',
    'type': 'video',
    'url': 'hiker://empty',
    'find_rule': r'js:$.require("index").home()',
    'pages': jsonEncode([
      for (final page in pages)
        {
          'col_type': 'movie_3',
          'path': page['path'],
          'name': page['name'] ?? '',
          'rule': r'$.exports = { home() { return 1; } }',
        },
    ]),
  });
  final program = HaikuoProgram(
    id: HaikuoProgram.makeId('多页测试', rawJson),
    name: '多页测试',
    rawJson: rawJson,
  );
  return HaikuoRuleData.tryParse(program)!;
}

void main() {
  group('规则自带多页 → 顶部 tab', () {
    test('入口页排最前，详情/播放/搜索页不进 tab', () {
      final pages = haikuoUiPages(
        rule(const [
          {'path': 'detail'},
          {'path': 'category'},
          {'path': 'index'},
          {'path': 'play'},
          {'path': 'rank'},
          {'path': 'search'},
        ]),
      );
      expect(pages.map((p) => p.path), ['index', 'category', 'rank']);
      expect(pages.map((p) => p.label), ['首页', '分类', '排行']);
      expect(pages.first.isEntry, isTrue);
      expect(pages.where((p) => p.isEntry).length, 1);
    });

    test('只有一页时不出 tab（浏览页照旧只出分类条）', () {
      expect(haikuoUiPages(rule(const [{ 'path': 'index'}])), isEmpty);
    });

    test('两页以上但去掉非 tab 页后只剩一页 → 也不出 tab', () {
      expect(
        haikuoUiPages(
          rule(const [
            {'path': 'index'},
            {'path': 'detail'},
          ]),
        ),
        isEmpty,
      );
    });

    test('认不出的 path 用尾段拼名字，不吃生路径', () {
      final pages = haikuoUiPages(
        rule(const [
          {'path': 'index'},
          {'path': 'hot_list'},
          {'path': 'new-topic'},
        ]),
      );
      expect(pages.map((p) => p.label), ['首页', 'Hot List', 'New Topic']);
    });

    test('多级 path 用最后一段命名', () {
      final pages = haikuoUiPages(
        rule(const [
          {'path': 'index'},
          {'path': 'pages/rank'},
        ]),
      );
      expect(pages.last.label, '排行');
    });
  });

  group('顶部 tab 真取数', () {
    test('点哪页就跑哪页的脚本，出那页的条目', () async {
      final program = HaikuoProgram(
        id: HaikuoProgram.makeId('多页取数', '{}'),
        name: '多页取数',
        rawJson: jsonEncode({
          'title': '多页取数',
          'type': 'video',
          'url': 'hiker://empty',
          'find_rule': r'js:$.require("index").home()',
          'pages': jsonEncode([
            {'path': 'index', 'name': '首页', 'rule': 'home'},
            {'path': 'rank', 'name': '排行', 'rule': 'home'},
          ]),
        }),
      );
      final scripts = <String>[];
      Future<dynamic> eval(String script, {int timeoutMs = 30000}) async {
        scripts.add(script);
        final rank = script.contains('hiker://page/rank');
        return {
          '__hkEnvelope': 1,
          'vars': <String, dynamic>{},
          'items': [
            {
              'title': rank ? '排行第一' : '首页第一',
              'pic': 'https://img.example.com/a.jpg',
              'url': 'https://api.example.com/detail/1',
              'col_type': 'movie_3',
            },
          ],
        };
      }

      final client = HaikuoSiteContentClient(
        program: program,
        rule: HaikuoRuleData.tryParse(program)!,
        evalFn: eval,
        varsStore: HaikuoVarsStore(),
      );
      final rankPage = await client.catalog('page:rank', 1);
      expect(rankPage.items.map((i) => i.title), ['排行第一']);
      expect(scripts.last, contains('hiker://page/rank'));

      final homePage = await client.catalog('page:index', 1);
      expect(homePage.items.map((i) => i.title), ['首页第一']);
    });
  });
}
