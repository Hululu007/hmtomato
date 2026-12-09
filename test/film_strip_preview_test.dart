import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/film_strip_preview_preferences.dart';
import 'package:fqapp/widgets/film_strip/film_strip_preview.dart';

void main() {
  group('filmStripPlayingIndexes 并发上限与可见挑选', () {
    test('可见卡多于上限时只挑 3 张且按可见比例优先', () {
      final picked = filmStripPlayingIndexes(
        offset: 114 * 8, // 中间份起点
        viewportWidth: 400,
        cardExtent: 114,
        itemCount: 8,
      );
      expect(picked.length, lessThanOrEqualTo(kFilmStripMaxConcurrent));
      expect(picked.toSet().length, picked.length);
    });

    test('半露出的卡（可见<0.6）不播', () {
      final picked = filmStripPlayingIndexes(
        offset: 114 * 8 + 80, // 首卡只露 34/114
        viewportWidth: 200,
        cardExtent: 114,
        itemCount: 8,
      );
      expect(picked, isNot(contains(0)));
    });

    test('无数据/零宽回空', () {
      expect(
        filmStripPlayingIndexes(
          offset: 0,
          viewportWidth: 400,
          cardExtent: 114,
          itemCount: 0,
        ),
        isEmpty,
      );
    });
  });

  group('filmStripAdvanceOffset marquee 推进与回卷', () {
    test('匀速推进不回卷', () {
      expect(
        filmStripAdvanceOffset(offset: 912, deltaPx: 28, loopWidth: 912),
        940,
      );
    });

    test('越过中间份尾回卷一份宽无缝续滚', () {
      expect(
        filmStripAdvanceOffset(offset: 1820, deltaPx: 28, loopWidth: 912),
        936,
      );
    });

    test('拖到中间份头之前回卷', () {
      expect(
        filmStripAdvanceOffset(offset: 900, deltaPx: 0, loopWidth: 912),
        1812,
      );
    });
  });

  group('FilmStripPreviewPreferences 开关', () {
    setUp(() {
      FilmStripPreviewPreferences.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
    });

    test('默认开，关后持久化', () async {
      final prefs = FilmStripPreviewPreferences.instance;
      await prefs.load();
      expect(prefs.enabled.value, isTrue);
      await prefs.set(false);
      expect(prefs.enabled.value, isFalse);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('film_strip_preview_enabled'), isFalse);
    });
  });

  group('FilmStripPreview 组件降级', () {
    testWidgets('无数据整条隐藏不占位', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FilmStripPreview(
            items: const [],
            resolve: (_) async => null,
            onTap: (_) {},
          ),
        ),
      );
      expect(find.byType(ListView), findsNothing);
    });

    testWidgets('取流失败保持海报不报错，点卡回调', (tester) async {
      FilmStripItem? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmStripPreview(
              items: const [
                FilmStripItem(
                  id: 'a',
                  title: '凡人修仙传',
                  cover: '',
                  badge: '动画/奇幻',
                ),
                FilmStripItem(id: 'b', title: '牧神记', cover: ''),
                FilmStripItem(id: 'c', title: '剑来第二季', cover: ''),
                FilmStripItem(id: 'd', title: '吞噬星空', cover: ''),
              ],
              resolve: (_) async => throw StateError('取流失败'),
              onTap: (item) => tapped = item,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('凡人修仙传'), findsWidgets);
      expect(find.text('动画/奇幻'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('凡人修仙传').first);
      expect(tapped?.id, 'a');
    });

    testWidgets('开关关：静态海报带不取流', (tester) async {
      FilmStripPreviewPreferences.instance.resetForTest();
      await FilmStripPreviewPreferences.instance.load();
      await FilmStripPreviewPreferences.instance.set(false);
      var resolveCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmStripPreview(
              items: const [
                FilmStripItem(id: 'a', title: '甲', cover: ''),
                FilmStripItem(id: 'b', title: '乙', cover: ''),
                FilmStripItem(id: 'c', title: '丙', cover: ''),
              ],
              resolve: (_) async {
                resolveCalls++;
                return null;
              },
              onTap: (_) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(resolveCalls, 0);
      expect(find.text('甲'), findsWidgets);
    });

    testWidgets('整条高度=常量，指示点不溢出压下方分类行', (tester) async {
      FilmStripPreviewPreferences.instance.resetForTest();
      await FilmStripPreviewPreferences.instance.load();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                FilmStripPreview(
                  items: const [
                    FilmStripItem(id: 'a', title: '甲', cover: ''),
                    FilmStripItem(id: 'b', title: '乙', cover: ''),
                    FilmStripItem(id: 'c', title: '丙', cover: ''),
                  ],
                  resolve: (_) async => null,
                  onTap: (_) {},
                ),
                const Text('分类胶囊行'),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final strip = tester.getRect(find.byType(FilmStripPreview));
      expect(kFilmStripPreviewHeight, 196);
      expect(strip.height, kFilmStripPreviewHeight);
      final capsule = tester.getRect(find.text('分类胶囊行'));
      expect(capsule.top, greaterThanOrEqualTo(strip.bottom));
      expect(tester.takeException(), isNull);
    });
  });
}
