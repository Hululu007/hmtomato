import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/film_strip_preview_preferences.dart';
import 'package:fqapp/services/preview_player_budget.dart';
import 'package:fqapp/widgets/cover_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('coverPreviewPickedIds', () {
    test('只挑可见够多且停留够久的，按比例降序限并发', () {
      final picked = coverPreviewPickedIds(
        candidates: {
          'a': (ratio: 1.0, dwell: const Duration(seconds: 2)),
          'b': (ratio: 0.9, dwell: const Duration(seconds: 1)),
          'c': (ratio: 0.8, dwell: const Duration(seconds: 3)),
          'd': (ratio: 0.7, dwell: const Duration(seconds: 1)),
          // 半露头不播。
          'e': (ratio: 0.4, dwell: const Duration(seconds: 5)),
          // 快速滑过不停留不播（防请求风暴）。
          'f': (ratio: 1.0, dwell: const Duration(milliseconds: 100)),
        },
        cap: 3,
      );
      expect(picked, ['a', 'b', 'c']);
    });

    test('cap 为 0 全不播（hero+胶片占满时封面让名额）', () {
      expect(
        coverPreviewPickedIds(
          candidates: {'a': (ratio: 1.0, dwell: const Duration(seconds: 2))},
          cap: 0,
        ),
        isEmpty,
      );
    });

    test('同比例停留久的先', () {
      final picked = coverPreviewPickedIds(
        candidates: {
          'new': (ratio: 1.0, dwell: const Duration(seconds: 1)),
          'old': (ratio: 1.0, dwell: const Duration(seconds: 4)),
        },
        cap: 1,
      );
      expect(picked, ['old']);
    });
  });

  group('PreviewPlayerBudget coverCap', () {
    setUp(() => PreviewPlayerBudget.instance.resetForTest());
    tearDown(() => PreviewPlayerBudget.instance.resetForTest());

    test('胶片带占满上限时封面仍有预留名额（录屏定根回归）', () {
      final budget = PreviewPlayerBudget.instance;
      expect(PreviewPlayerBudget.maxTotal, 4);
      expect(budget.filmStripCap, 2);
      expect(budget.coverCap, 4);
      // 胶片带 pinned 常驻占满自己的上限，网格封面仍有 2 个。
      budget.setFilmStripActive(budget.filmStripCap);
      expect(budget.coverCap, PreviewPlayerBudget.coverReserve);
      // hero 在播时胶片上限同步收紧，预留不被挤。
      budget.setHeroActive(true);
      expect(budget.filmStripCap, 1);
      budget.setFilmStripActive(budget.filmStripCap);
      expect(budget.coverCap, PreviewPlayerBudget.coverReserve);
      budget.setFilmStripActive(9);
      expect(budget.coverCap, 0, reason: '超报不为负');
    });

    test('多条胶片带聚合记账、共享上限不各占一份', () {
      final budget = PreviewPlayerBudget.instance;
      final stripA = Object();
      final stripB = Object();
      budget.setFilmStripActiveFor(stripA, 2);
      expect(budget.filmStripActive.value, 2);
      expect(budget.filmStripCapFor(stripB), 0, reason: 'A 占满 B 无名额');
      expect(budget.filmStripCapFor(stripA), 2, reason: '自己不扣自己');
      budget.setFilmStripActiveFor(stripA, 1);
      expect(budget.filmStripCapFor(stripB), 1);
      budget.setFilmStripActiveFor(stripB, 1);
      expect(budget.filmStripActive.value, 2);
      expect(budget.coverCap, PreviewPlayerBudget.coverReserve);
      budget.setFilmStripActiveFor(stripA, 0);
      budget.setFilmStripActiveFor(stripB, 0);
      expect(budget.filmStripActive.value, 0);
    });
  });

  group('CoverPreviewLayer 触发路径', () {
    setUp(() {
      PreviewPlayerBudget.instance.resetForTest();
      FilmStripPreviewPreferences.instance.resetForTest();
      SharedPreferences.setMockInitialValues({});
    });
    tearDown(() {
      PreviewPlayerBudget.instance.resetForTest();
      FilmStripPreviewPreferences.instance.resetForTest();
    });

    Future<void> pumpCards(
      WidgetTester tester,
      List<({String id, CoverPreviewResolver resolve})> cards,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                for (final card in cards)
                  SizedBox(
                    width: 100,
                    height: 140,
                    child: CoverPreviewLayer(
                      previewId: card.id,
                      resolve: card.resolve,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // dwell 按真实时钟计（DateTime.now），假时钟 pump 不够：
      // 先 pump 一帧登记可见，再真实等过停留门槛后 pump 轮询。
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 750)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    testWidgets('胶片占满时网格封面仍触发取流，失败卡不占位轮到下一张', (tester) async {
      final budget = PreviewPlayerBudget.instance;
      budget.setFilmStripActive(budget.filmStripCap);
      final calls = <String>[];
      CoverPreviewResolver resolver(String id) => () async {
        calls.add(id);
        return null;
      };
      await pumpCards(tester, [
        (id: 'a', resolve: resolver('a')),
        (id: 'b', resolve: resolver('b')),
        (id: 'c', resolve: resolver('c')),
      ]);
      // 封面预留 2 名额：a/b 先试、失败进冷却后 c 轮到，
      // 不被失败卡占位堵死（旧实现 c 永不触发）。
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(calls, containsAll(['a', 'b', 'c']));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('同 previewId 两张卡都触发（双挂载不互相覆盖）', (tester) async {
      final calls = <int>[];
      CoverPreviewResolver resolver(int n) => () async {
        calls.add(n);
        return null;
      };
      await pumpCards(tester, [
        (id: 'site:x:1', resolve: resolver(1)),
        (id: 'site:x:1', resolve: resolver(2)),
      ]);
      expect(calls, containsAll([1, 2]));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
