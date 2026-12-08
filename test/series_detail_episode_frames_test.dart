import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/episode_still_preferences.dart';
import 'package:fqapp/widgets/series_detail/series_detail_episode_stills.dart';
import 'package:fqapp/widgets/series_detail/series_detail_episodes.dart';

/// 选集预览：站不给每集图时用「这一集的真实截帧」当瓦片图。
///
/// 用户截图那种 114 集、《妈》一排全数字的情况——上一版把封面轮转砍掉之后
/// 就退化成了数字格。现在多了一档「本地截帧」：只要这台设备能截帧，版式
/// 先撑起来，截好一帧就把那一格换成真画面，而且截帧压过按集号猜的剧照。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EpisodeStillPreferences.instance.resetForTest();
  });

  Chapter ep(int index, {String pic = '', String? title}) => Chapter(
    itemId: 'e$index',
    title: title ?? '第${index + 1}集',
    volumeName: '',
    pic: pic,
  );

  group('截帧这一档的优先级', () {
    test('集自带图 > 本地截帧 > 刮削剧照 > 剧照池', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0, pic: 'own.jpg'), ep(1), ep(2), ep(3)],
        seriesStills: const ['s1.jpg', 's2.jpg'],
        tmdbStills: const {2: 'https://img/still2.jpg'},
        frameFiles: const {1: '/tmp/frames/e1.jpg'},
        absoluteUrl: (raw) => 'https://cdn/$raw',
      );
      expect(resolver.urlFor(0), 'https://cdn/own.jpg', reason: '源给的每集图最准');
      expect(resolver.urlFor(1), '/tmp/frames/e1.jpg', reason: '真截帧压过按集号猜的剧照');
      expect(resolver.urlFor(2), 'https://img/still2.jpg');
      expect(resolver.urlFor(3), startsWith('https://cdn/s'));
    });

    test('一张图都没有、但能截帧时，剧照版式照样撑起来', () {
      final off = EpisodeStillResolver(episodes: [ep(0), ep(1)]);
      expect(off.hasAnyImage, isFalse, reason: '没图又没截帧 → 退集名小格');

      final on = EpisodeStillResolver(
        episodes: [ep(0), ep(1)],
        captureEnabled: true,
      );
      expect(on.hasAnyImage, isTrue, reason: '截帧是一条待补的图源，版式要先在');
      expect(on.urlFor(0), isEmpty, reason: '还没截到，先画集号');
    });

    test('只有一张封面时仍然不轮转（不让一排格子长一样）', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0), ep(1), ep(2)],
        seriesStills: const ['only.jpg'],
        seriesCover: 'cover.jpg',
      );
      expect(resolver.hasAnyImage, isFalse);
      expect(resolver.urlFor(0), isEmpty);
    });
  });

  group('选集剧照网格', () {
    testWidgets('能截帧时渲染剧照版式，并把当前显示的下标交给宿主补图', (tester) async {
      final episodes = [for (var i = 0; i < 20; i++) ep(i)];
      final requested = <List<int>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeriesDetailEpisodes(
                episodes: episodes,
                currentIndex: 0,
                watched: const <int>{},
                initialRange: 0,
                pageSize: 50,
                statusText: null,
                hasRelatedSeries: false,
                onOpenRelatedSeries: () {},
                loading: false,
                failed: false,
                onRetry: () {},
                onSelect: (_) {},
                stillResolver: EpisodeStillResolver(
                  episodes: episodes,
                  captureEnabled: true,
                ),
                onNeedStills: (indices) => requested.add(indices),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('series-episode-still-grid')),
        findsOneWidget,
      );
      expect(requested, isNotEmpty, reason: '宿主据此逐格截帧');
      expect(requested.first, isNotEmpty);
      // 一段先给 12 格（剧照瓦片比集名小格高），不一次开 20 路流。
      expect(requested.first.length, lessThanOrEqualTo(12));
    });

    testWidgets('关掉选集剧照开关就回集名小格，也不排截帧', (tester) async {
      final episodes = [for (var i = 0; i < 6; i++) ep(i)];
      var asked = 0;
      EpisodeStillPreferences.instance.setShowStills(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeriesDetailEpisodes(
                episodes: episodes,
                currentIndex: 0,
                watched: const <int>{},
                initialRange: 0,
                pageSize: 50,
                statusText: null,
                hasRelatedSeries: false,
                onOpenRelatedSeries: () {},
                loading: false,
                failed: false,
                onRetry: () {},
                onSelect: (_) {},
                stillResolver: EpisodeStillResolver(
                  episodes: episodes,
                  captureEnabled: true,
                ),
                onNeedStills: (_) => asked++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('series-episode-still-grid')),
        findsNothing,
      );
      expect(asked, 0, reason: '关掉后不再排截帧');
      // 集名小格还在（选集本身照常可用）。
      expect(find.byKey(const ValueKey('series-episode-0')), findsOneWidget);
    });
  });
}
