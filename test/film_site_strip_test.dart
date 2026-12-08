import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_models.dart';
import 'package:fqapp/actress/actress_ranking.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/film_strip_preview_preferences.dart';
import 'package:fqapp/widgets/film_strip/film_site_strip.dart';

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

  group('女优排名', () {
    test('按有效作品数降序、只留本地条目', () {
      final ranked = rankActresses(const [
        ActressPerson(localId: 1, displayName: '甲', worksCount: 10),
        ActressPerson(localId: 2, displayName: '乙', rosterWorks: 2636),
        ActressPerson(localId: 0, displayName: '丙', worksCount: 9999),
        ActressPerson(localId: 3, displayName: '丁', worksCount: 100),
      ]);
      expect(ranked.map((e) => e.displayName), ['乙', '丁', '甲']);
      expect(actressEffectiveWorks(ranked.first), 2636);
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
