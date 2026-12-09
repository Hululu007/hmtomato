import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/parse_fallback.dart';

void main() {
  group('buildParseUrl', () {
    test('占位填编码地址', () {
      expect(
        buildParseUrl('https://jx.example/?url={url}', 'https://v.example/a?b=1'),
        'https://jx.example/?url=https%3A%2F%2Fv.example%2Fa%3Fb%3D1',
      );
    });
    test('无占位拼末尾', () {
      expect(
        buildParseUrl('https://jx.example/?url=', 'https://v.example/a'),
        'https://jx.example/?url=https%3A%2F%2Fv.example%2Fa',
      );
    });
  });

  group('sniffStreamUrl', () {
    test('HTML 嗅 m3u8 优先于 mp4', () {
      const body =
          '<video src="https://cdn.example/a.mp4"></video>'
          '<script>var u="https://cdn.example/b.m3u8?token=1";</script>';
      expect(sniffStreamUrl(body), 'https://cdn.example/b.m3u8?token=1');
    });
    test('JSON 转义斜杠与 &amp;', () {
      const body = r'{"url":"https:\/\/cdn.example\/c.m3u8?a=1&amp;b=2"}';
      expect(sniffStreamUrl(body), 'https://cdn.example/c.m3u8?a=1&b=2');
    });
    test('嗅不到回空', () {
      expect(sniffStreamUrl('<html>no stream</html>'), '');
      expect(sniffStreamUrl(''), '');
    });
  });

  test('健康度排序活源提前、同分保序', () {
    const sources = [
      ParseSource(name: 'a', template: 'a', success: 0, fail: 3),
      ParseSource(name: 'b', template: 'b', success: 5, fail: 1),
      ParseSource(name: 'c', template: 'c', success: 1, fail: 1),
      ParseSource(name: 'd', template: 'd', success: 2, fail: 2),
    ];
    expect(
      sortParseSourcesByHealth(sources).map((s) => s.name).toList(),
      ['b', 'c', 'd', 'a'],
    );
  });

  group('ParseFallbackStore.resolve', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('无源回空', () async {
      final store = ParseFallbackStore(fetcher: (_) async => '');
      expect(await store.resolve('https://v.example/a'), '');
    });

    test('轮换：首源失败切次源并记健康度', () async {
      final store = ParseFallbackStore(
        fetcher: (url) async {
          if (url.contains('bad.example')) throw StateError('down');
          return '{"url":"https://cdn.example/ok.m3u8"}';
        },
      );
      await store.save(const [
        ParseSource(name: 'bad', template: 'https://bad.example/?url={url}'),
        ParseSource(name: 'good', template: 'https://good.example/?url={url}'),
      ]);
      expect(
        await store.resolve('https://v.example/a'),
        'https://cdn.example/ok.m3u8',
      );
      final saved = await store.load();
      expect(saved.firstWhere((s) => s.name == 'bad').fail, 1);
      expect(saved.firstWhere((s) => s.name == 'good').success, 1);
    });

    test('单源超时封顶切下一个', () async {
      final store = ParseFallbackStore(
        timeout: const Duration(milliseconds: 50),
        fetcher: (url) async {
          if (url.contains('slow.example')) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
          return 'https://cdn.example/fast.mp4';
        },
      );
      await store.save(const [
        ParseSource(name: 'slow', template: 'https://slow.example/?url={url}'),
        ParseSource(name: 'fast', template: 'https://fast.example/?url={url}'),
      ]);
      expect(
        await store.resolve('https://v.example/a'),
        'https://cdn.example/fast.mp4',
      );
    });

    test('非 http 页址不解析', () async {
      final store = ParseFallbackStore(fetcher: (_) async => 'x');
      expect(await store.resolve('magnet:?xt=1'), '');
    });
  });
}
