import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/film_strip_preview_preferences.dart';
import 'package:fqapp/widgets/film_strip/film_site_strip.dart';
import 'package:fqapp/widgets/film_strip/hourly_rotation.dart';

DramaSiteItem _item(
  String id, {
  String cover = 'https://x/c.jpg',
  String kind = '',
}) => DramaSiteItem(id: id, title: '片$id', cover: cover, kind: kind);

void main() {
  group('影视区排名胶卷带挑选', () {
    test('只留有封面非 folder、去重保序截 8', () {
      final picked = pickFilmStripRankingItems([
        _item('a'),
        _item('b', cover: ''),
        _item('c', kind: 'folder'),
        _item('a'),
        for (var i = 0; i < 10; i++) _item('n$i'),
      ]);
      expect(picked.map((e) => e.id), [
        'a',
        'n0',
        'n1',
        'n2',
        'n3',
        'n4',
        'n5',
        'n6',
      ]);
    });

    test('热门分类优先，无热门回当前分类', () {
      expect(
        pickFilmStripCategoryId(const [
          DramaSiteCategory('new', '最新更新'),
          DramaSiteCategory('hot', '热门'),
          DramaSiteCategory('sub', '中文字幕'),
        ], 'new'),
        'hot',
      );
      expect(
        pickFilmStripCategoryId(const [
          DramaSiteCategory('new', '最新更新'),
        ], 'new'),
        'new',
      );
    });
  });

  group('每小时轮换取样', () {
    final pool = [for (var i = 0; i < 40; i++) i];
    final t1 = DateTime(2026, 12, 9, 1, 5);
    final t2 = DateTime(2026, 12, 9, 1, 55);
    final t3 = DateTime(2026, 12, 9, 2, 5);

    test('同小时稳定（重进一致）、跨小时换一批', () {
      final a = hourlySample(pool, 8, now: t1, salt: 'actress-strip');
      final b = hourlySample(pool, 8, now: t2, salt: 'actress-strip');
      final c = hourlySample(pool, 8, now: t3, salt: 'actress-strip');
      expect(a, b);
      expect(a.length, 8);
      expect(a.toSet().length, 8);
      expect(c, isNot(a));
    });

    test('不同 salt 各换各的批；池不足全取不重复', () {
      final a = hourlySample(pool, 8, now: t1, salt: 'actress-strip');
      final b = hourlySample(pool, 8, now: t1, salt: 'film-strip:s1');
      expect(b, isNot(a));
      final small = hourlySample(const [1, 2, 3], 8, now: t1);
      expect(small.toSet(), {1, 2, 3});
      expect(hourlySample(const <int>[], 8, now: t1), isEmpty);
    });

    test('小时桶整点为界', () {
      expect(hourlyBucket(t1), hourlyBucket(t2));
      expect(hourlyBucket(t3), hourlyBucket(t1) + 1);
    });
  });

  group('FilmSiteStrip 海报先行', () {
    setUp(() async {
      FilmStripPreviewPreferences.instance.resetForTest();
      await FilmStripPreviewPreferences.instance.load();
      await FilmStripPreviewPreferences.instance.set(false);
    });

    testWidgets('取数中占位带可见不整条消失', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmSiteStrip(
              siteId: 's1',
              categoryId: 'new',
              loader: (_, _) => Completer<List<DramaSiteItem>>().future,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey('film-site-strip-placeholder')),
        findsOneWidget,
      );
      expect(find.text('胶卷加载中…'), findsOneWidget);
    });

    testWidgets('取数成功出排名卡 TOP 角标', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmSiteStrip(
              siteId: 's1',
              categoryId: 'new',
              loader: (_, _) async => [_item('a'), _item('b'), _item('c')],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('片a'), findsWidgets);
      expect(find.textContaining('TOP1'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('取数失败保留占位可重试不隐藏', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmSiteStrip(
              siteId: 's1',
              categoryId: 'new',
              loader: (_, _) async {
                calls++;
                if (calls == 1) throw StateError('boom');
                return [_item('a'), _item('b'), _item('c')];
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('胶卷暂无 · 点我重试'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('film-site-strip-placeholder')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('片a'), findsWidgets);
    });
  });
}
