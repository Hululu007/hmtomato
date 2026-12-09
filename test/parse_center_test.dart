import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/parse_center.dart';

void main() {
  group('按站路由', () {
    const sources = [
      ParseCenterSource(name: '通用', template: 'https://a.example/?url={url}'),
      ParseCenterSource(
        name: '影视专站',
        template: 'https://b.example/?url={url}',
        sites: ['*.iqiyi.com'],
      ),
      ParseCenterSource(
        name: '停用',
        template: 'https://c.example/?url={url}',
        sites: ['www.iqiyi.com'],
        enabled: false,
      ),
      ParseCenterSource(
        name: '不命中',
        template: 'https://d.example/?url={url}',
        sites: ['*.youku.com'],
      ),
    ];

    test('专站排通用前，停用与不命中剔除', () {
      final ordered = routeParseCenterSources(
        sources,
        'https://www.iqiyi.com/v_1.html',
        nowMs: 0,
      );
      expect([for (final s in ordered) s.name], ['影视专站', '通用']);
    });

    test('健康度排序与冷却沉底', () {
      const list = [
        ParseCenterSource(
          name: '低健康',
          template: 'https://a.example/?url={url}',
          success: 0,
          fail: 5,
        ),
        ParseCenterSource(
          name: '高健康',
          template: 'https://b.example/?url={url}',
          success: 9,
          fail: 1,
        ),
        ParseCenterSource(
          name: '冷却中',
          template: 'https://c.example/?url={url}',
          success: 99,
          cooldownUntilMs: 100000,
        ),
      ];
      final ordered = routeParseCenterSources(
        list,
        'https://x.example/v',
        nowMs: 1000,
      );
      expect([for (final s in ordered) s.name], ['高健康', '低健康', '冷却中']);
    });
  });

  test('模板拼址与嗅探', () {
    expect(
      buildParseCenterUrl(
        'https://p.example/?url={url}',
        'https://v.example/a?b=1',
      ),
      'https://p.example/?url=https%3A%2F%2Fv.example%2Fa%3Fb%3D1',
    );
    expect(
      sniffParseCenterStream(
        r'{"url":"https:\/\/cdn.example\/a.mp4","hls":"https://cdn.example/b.m3u8?x=1&amp;y=2"}',
      ),
      'https://cdn.example/b.m3u8?x=1&y=2',
    );
    expect(sniffParseCenterStream('no stream'), '');
  });

  test('导入清单去重并兼容兜底批形态', () {
    const existing = [
      ParseCenterSource(name: '旧', template: 'https://a.example/?url={url}'),
    ];
    final merged = importParseCenterSources(
      existing,
      jsonEncode([
        {'name': '旧重复', 'template': 'https://a.example/?url={url}'},
        {'name': '新', 'template': 'https://b.example/?url={url}'},
        {'name': '无模板', 'template': ''},
      ]),
    );
    expect([for (final s in merged) s.name], ['旧', '新']);
    expect(merged.last.sites, ['*']);
  });

  group('聚合解析', () {
    Future<ParseCenterStore> storeWith(
      List<ParseCenterSource> sources,
      ParseCenterFetcher fetcher, {
      int nowMs = 1000,
    }) async {
      SharedPreferences.setMockInitialValues({
        kParseCenterSourcesKey: jsonEncode([
          for (final s in sources) s.toJson(),
        ]),
      });
      return ParseCenterStore(
        fetcher: fetcher,
        sniffInterval: Duration.zero,
        nowMs: () => nowMs,
      );
    }

    test('自动点播嗅探重试后命中并记成功', () async {
      var calls = 0;
      final store = await storeWith(
        const [
          ParseCenterSource(
            name: '源',
            template: 'https://p.example/?url={url}',
          ),
        ],
        (url) async {
          calls++;
          return calls < 3
              ? '<html>loading</html>'
              : 'https://cdn.example/drama.m3u8';
        },
      );
      final url = await store.resolve('https://drama.example/ep/1');
      expect(url, 'https://cdn.example/drama.m3u8');
      expect(calls, 3);
      final saved = await store.load();
      expect(saved.single.success, 1);
      expect(saved.single.consecutiveFail, 0);
    });

    test('失败切下一源，连败达阈进冷却', () async {
      final store = await storeWith(
        const [
          ParseCenterSource(
            name: '坏源',
            template: 'https://bad.example/?url={url}',
            consecutiveFail: kParseCenterCooldownAfter - 1,
          ),
          ParseCenterSource(
            name: '好源',
            template: 'https://good.example/?url={url}',
          ),
        ],
        (url) async => url.contains('bad.example')
            ? '<html>no</html>'
            : 'https://cdn.example/ok.mp4',
      );
      final url = await store.resolve('https://drama.example/ep/2');
      expect(url, 'https://cdn.example/ok.mp4');
      final saved = await store.load();
      final bad = saved.firstWhere((s) => s.name == '坏源');
      expect(bad.fail, 1);
      expect(bad.inCooldown(1000), isTrue);
    });

    test('无可用源回空串', () async {
      final store = await storeWith(
        kParseCenterBuiltinSkeleton,
        (url) async => 'https://cdn.example/never.m3u8',
      );
      expect(await store.resolve('https://drama.example/ep/3'), '');
    });
  });

  test('中心表为空时迁移兜底批源表', () async {
    SharedPreferences.setMockInitialValues({
      kParseFallbackSourcesKey: jsonEncode([
        {
          'name': '兜底源',
          'template': 'https://p.example/?url={url}',
          'success': 2,
          'fail': 1,
        },
      ]),
    });
    final store = ParseCenterStore(fetcher: (_) async => '');
    final loaded = await store.load();
    expect(loaded.single.name, '兜底源');
    expect(loaded.single.health, 1);
  });
}
