import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/drama_detail_cache.dart';
import 'package:fqapp/services/drama_site_content.dart';

/// 书架/收藏打开慢的根因之一：每点一次都要现打一次上游目录。
/// 这份缓存要能真的省掉重复请求，同时又不能把过期目录一直喂给页面。
void main() {
  DramaSiteDetail detail(String title) => DramaSiteDetail(
    id: 'book-1',
    title: title,
    cover: '',
    episodes: const [],
  );

  test('第二次读取命中缓存，不再跑 loader', () async {
    var calls = 0;
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    Future<DramaSiteDetail> load() async {
      calls++;
      return detail('第一版');
    }

    final first = await cache.resolve(
      siteId: 'site',
      seriesId: 'book-1',
      loader: load,
    );
    final second = await cache.resolve(
      siteId: 'site',
      seriesId: 'book-1',
      loader: load,
    );

    expect(calls, 1);
    expect(first.title, '第一版');
    expect(second.title, '第一版');
  });

  test('同键并发只打一次上游', () async {
    var calls = 0;
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    Future<DramaSiteDetail> load() async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return detail('并发');
    }

    await Future.wait([
      cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load),
      cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load),
      cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load),
    ]);

    expect(calls, 1);
  });

  test('不同书各存一份', () async {
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    final a = await cache.resolve(
      siteId: 'site',
      seriesId: 'a',
      loader: () async => detail('A'),
    );
    final b = await cache.resolve(
      siteId: 'site',
      seriesId: 'b',
      loader: () async => detail('B'),
    );
    expect(a.title, 'A');
    expect(b.title, 'B');
  });

  test('过期后重新取上游', () async {
    var clock = Duration.zero;
    var calls = 0;
    final cache = DramaSiteDetailCache.forTest(now: () => clock);
    Future<DramaSiteDetail> load() async {
      calls++;
      return detail('第 $calls 次');
    }

    await cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load);
    clock = DramaSiteDetailCache.timeToLive + const Duration(seconds: 1);
    final again = await cache.resolve(
      siteId: 'site',
      seriesId: 'book-1',
      loader: load,
    );

    expect(calls, 2);
    expect(again.title, '第 2 次');
  });

  test('失败不缓存，下次还会重试', () async {
    var calls = 0;
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    Future<DramaSiteDetail> load() async {
      calls++;
      if (calls == 1) throw StateError('上游挂了');
      return detail('第二次成功');
    }

    await expectLater(
      cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load),
      throwsStateError,
    );
    final second = await cache.resolve(
      siteId: 'site',
      seriesId: 'book-1',
      loader: load,
    );

    expect(calls, 2);
    expect(second.title, '第二次成功');
  });

  test('put 进来的目录能被直接读到（详情页已有目录时暖缓存）', () async {
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    cache.put(siteId: 'site', seriesId: 'book-1', detail: detail('暖好的'));
    var called = false;
    final hit = await cache.resolve(
      siteId: 'site',
      seriesId: 'book-1',
      loader: () async {
        called = true;
        return detail('不该走到这里');
      },
    );
    expect(called, isFalse);
    expect(hit.title, '暖好的');
  });

  test('invalidate 之后重新取上游', () async {
    final cache = DramaSiteDetailCache.forTest(now: () => Duration.zero);
    var calls = 0;
    Future<DramaSiteDetail> load() async {
      calls++;
      return detail('v$calls');
    }

    await cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load);
    cache.invalidate(siteId: 'site', seriesId: 'book-1');
    await cache.resolve(siteId: 'site', seriesId: 'book-1', loader: load);
    expect(calls, 2);
  });
}
