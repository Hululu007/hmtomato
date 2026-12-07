import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/skeletons/grid_dense_skeleton.dart';
import 'package:fqapp/skeletons/skeleton_registry.dart';
import 'package:fqapp/services/app_skeleton.dart';
import 'package:fqapp/services/drama_site_content.dart';

/// 2026-12-07（REPORT_V4 方案 A）：海阔女优页那类「一次给几十张作品卡」的
/// 详情脚本，以前 `movie_*` 普通地址卡被整条静默丢弃，规则侧只能把作品
/// 硬塞成 1–24 数字选集按钮。壳侧改成：作品卡全量收进 `detail.works`，
/// 详情页按海报网格画，点卡进作品详情页再播。
///
/// 同时钉住新骨架「密排宫格」的枚举与注册（第 7 套）。
void main() {
  group('海阔详情作品区', () {
    test('movie_3 普通地址卡全量进 works，播放入口仍进 episodes', () {
      final raw = <dynamic>[
        {
          'title': '波多野结衣',
          'pic': 'https://img.example.com/actress.jpg',
          'url': 'https://missav.live/cn/pbd',
          'col_type': 'movie_1',
        },
        {'title': '简介正文', 'url': '', 'col_type': 'rich_text'},
        for (var i = 0; i < 36; i++)
          {
            'title': '作品 $i',
            'pic': 'https://img.example.com/w$i.jpg@Referer=https://missav.live/',
            'url': 'https://missav.live/cn/abc-$i',
            'col_type': 'movie_3',
          },
        {
          'title': '第 1 集',
          'url': 'https://missav.live/cn/abc-0@lazyRule=.js:(function(){return 1})()',
          'col_type': 'text_2',
        },
      ];
      final detail = haikuoMapDetailItems(
        raw,
        fallbackId: 'https://missav.live/cn/abc-0',
        fallbackTitle: '作品 0',
        fallbackCover: '',
      );
      expect(detail.works.length, 36);
      expect(detail.works.first.title, '作品 0');
      // 封面后缀被剥干净，头留在 picHeaders 上（指南 3.7）。
      expect(detail.works.first.cover, 'https://img.example.com/w0.jpg');
      expect(
        detail.works.first.picHeaders['Referer'],
        'https://missav.live/',
      );
      // 播放入口照旧进选集，不混进作品。
      expect(detail.episodes.length, 1);
      expect(detail.episodes.single.videoId, contains('@lazyRule='));
      expect(
        detail.works.any((w) => w.id.contains('@lazyRule=')),
        isFalse,
      );
    });

    test('没有网格卡时 works 为空，老行为不变', () {
      final detail = haikuoMapDetailItems(
        const <dynamic>[
          {'title': '某片', 'pic': 'https://img/a.jpg', 'url': 'https://s/v/1'},
          {'title': '第 1 集', 'url': 'https://s/play/1', 'col_type': 'text_2'},
        ],
        fallbackId: 'https://s/v/1',
        fallbackTitle: '某片',
        fallbackCover: '',
      );
      expect(detail.works, isEmpty);
      expect(detail.episodes.length, 1);
    });
  });

  group('密排宫格骨架', () {
    test('枚举往返与注册表', () {
      expect(appSkeletonName(AppSkeleton.gridDense), 'gridDense');
      expect(appSkeletonFromName('gridDense'), AppSkeleton.gridDense);
      expect(appSkeletonLabel(AppSkeleton.gridDense), '密排宫格');
      expect(appSkeletonDescription(AppSkeleton.gridDense), isNotEmpty);
      expect(homeSkeletonFor(AppSkeleton.gridDense), isA<GridDenseHomeSkeleton>());
      expect(homeSkeletonRegistry[AppSkeleton.gridDense]!.id, AppSkeleton.gridDense);
    });

    test('七套骨架都在：自带结构不进注册表，其余六套有实现', () {
      expect(AppSkeleton.values.length, 7);
      expect(AppSkeleton.classic.isBuiltin, isTrue);
      expect(homeSkeletonFor(AppSkeleton.classic), isNull);
      for (final skeleton in AppSkeleton.values) {
        if (skeleton.isBuiltin) continue;
        expect(homeSkeletonFor(skeleton), isNotNull, reason: '${skeleton.name}');
      }
    });
  });
}
