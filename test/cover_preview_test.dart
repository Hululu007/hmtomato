import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/preview_player_budget.dart';
import 'package:fqapp/widgets/cover_preview.dart';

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
          candidates: {
            'a': (ratio: 1.0, dwell: const Duration(seconds: 2)),
          },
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

    test('总上限 3，hero 与胶片优先，封面用剩余', () {
      final budget = PreviewPlayerBudget.instance;
      expect(budget.coverCap, 3);
      budget.setHeroActive(true);
      expect(budget.coverCap, 2);
      budget.setFilmStripActive(2);
      expect(budget.coverCap, 0);
      budget.setFilmStripActive(5);
      expect(budget.coverCap, 0, reason: '不为负');
      budget.setHeroActive(false);
      budget.setFilmStripActive(1);
      expect(budget.coverCap, 2);
    });
  });
}
