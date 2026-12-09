import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/widgets/film_strip/drama_film_strip.dart';
import 'package:fqapp/widgets/film_strip/film_strip_preview.dart';

MediaItem _item(String id, {String cover = 'https://x/c.jpg'}) => MediaItem(
  id: id,
  title: '剧$id',
  cover: cover,
  author: '',
  badge: '',
  ep: '全30集',
  kind: 'video',
);

void main() {
  group('pickDramaFilmStripItems', () {
    test('只留有封面、去重保序、截断', () {
      final picked = pickDramaFilmStripItems([
        _item('1'),
        _item('2', cover: ''),
        _item('1'),
        _item('3'),
      ], limit: 2);
      expect(picked.map((e) => e.id), ['1', '3']);
    });
  });

  testWidgets('胶卷带渲染卡片并自动取流预览、点卡回调', (tester) async {
    final resolved = <String>[];
    MediaItem? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DramaFilmStrip(
            items: [for (var i = 0; i < 10; i++) _item('$i')],
            salt: '看剧',
            onTap: (item) => tapped = item,
            resolvePreview: (item) async {
              resolved.add(item.id);
              return null; // 取流失败留海报，不卡
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(FilmStripPreview), findsOneWidget);
    expect(find.textContaining('TOP'), findsWidgets);
    // 自动播放预览：可见卡应发起取流（失败跳过保持海报）。
    expect(resolved, isNotEmpty);
    await tester.tap(find.byType(FilmStripPreview));
    await tester.pump();
    expect(tapped, isNotNull);
    // 清理 marquee ticker。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('DramaPreviewSourceCache', () {
    test('失败不缓存，下一圈重试可成功', () async {
      final cache = DramaPreviewSourceCache();
      var calls = 0;
      Future<FilmStripSource?> load() async {
        calls++;
        return calls == 1 ? null : const FilmStripSource('https://x/v.m3u8');
      }

      expect(await cache.resolve('1', load), isNull);
      final retry = await cache.resolve('1', load);
      expect(retry?.url, 'https://x/v.m3u8');
      expect(calls, 2);
    });

    test('成功缓存复用，在飞共享一程', () async {
      final cache = DramaPreviewSourceCache();
      var calls = 0;
      Future<FilmStripSource?> load() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return const FilmStripSource('https://x/v.m3u8');
      }

      final both = await Future.wait([
        cache.resolve('1', load),
        cache.resolve('1', load),
      ]);
      expect(both.every((s) => s != null), isTrue);
      await cache.resolve('1', load);
      expect(calls, 1);
    });

    test('抛错按失败处理不缓存', () async {
      final cache = DramaPreviewSourceCache();
      var calls = 0;
      Future<FilmStripSource?> load() async {
        calls++;
        if (calls == 1) throw StateError('boom');
        return const FilmStripSource('https://x/v.m3u8');
      }

      expect(await cache.resolve('1', load), isNull);
      expect((await cache.resolve('1', load))?.url, 'https://x/v.m3u8');
    });
  });

  testWidgets('无封面条目整条隐藏不占位', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DramaFilmStrip(
            items: [_item('1', cover: '')],
            salt: '看剧',
            onTap: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(FilmStripPreview), findsNothing);
  });
}
