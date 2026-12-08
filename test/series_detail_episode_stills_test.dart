import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/episode_still_preferences.dart';
import 'package:fqapp/widgets/series_detail/series_detail_episode_stills.dart';
import 'package:fqapp/tmdb/tmdb_metadata.dart' show episodeNumberFromTitle;
import 'package:fqapp/widgets/series_detail/series_detail_episodes.dart';

/// 影视区详情页的选集剧照（照 tvbox-silicon 的 `TMDBEpisodeTile`）：
/// 三档图源（集自带图 → 刮削到的该集剧照 → 本片剧照池按集号轮流）、
/// 池去重、一集都没有就回集名小格、开关关掉立刻回旧版式。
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

  group('EpisodeStillResolver 三档图源', () {
    test('集自带图压过一切', () {
      final resolver = EpisodeStillResolver(
        episodes: [
          ep(0, pic: 'own1.jpg'),
          ep(1),
        ],
        seriesStills: const ['s1.jpg', 's2.jpg'],
        seriesCover: 'cover.jpg',
        tmdbStills: const {0: 'https://img/still0.jpg'},
        absoluteUrl: (raw) => 'https://cdn/$raw',
      );
      expect(resolver.urlFor(0), 'https://cdn/own1.jpg');
    });

    test('刮削剧照压过剧照池', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0), ep(1)],
        seriesStills: const ['s1.jpg', 's2.jpg'],
        tmdbStills: const {0: 'https://img/still0.jpg'},
        absoluteUrl: (raw) => 'https://cdn/$raw',
      );
      expect(resolver.urlFor(0), 'https://img/still0.jpg');
      // 没刮到的那集落回剧照池（池 ≥2 张才轮转）。
      expect(resolver.urlFor(1), 'https://cdn/s2.jpg');
    });

    test('剧照池按集号轮流，封面当最后一档一起轮（12.59 口径）', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0), ep(1), ep(2)],
        seriesStills: const ['s1.jpg', 's2.jpg'],
        seriesCover: 'cover.jpg',
        absoluteUrl: (raw) => raw,
      );
      expect(resolver.pool, ['s1.jpg', 's2.jpg', 'cover.jpg']);
      expect(
        [for (var i = 0; i < 3; i++) resolver.urlFor(i)],
        ['s1.jpg', 's2.jpg', 'cover.jpg'],
      );
      final duplicated = EpisodeStillResolver(
        episodes: [ep(0)],
        seriesStills: const ['same.jpg', 'same.jpg'],
        seriesCover: 'same.jpg',
      );
      expect(duplicated.pool, ['same.jpg']);
      expect(duplicated.hasAnyImage, isTrue);
    });

    test('只有一张封面时也切剧照版式：封面 + 集号角标（12.59 兜底）', () {
      // 2026-12-08 用户回滚：截帧那条路在这类站截不出图，整排只剩集号格，
      // 比原来的封面铺垫更空。所以退回 12.59：单张封面参与轮转。
      final resolver = EpisodeStillResolver(
        episodes: [for (var i = 0; i < 8; i++) ep(i)],
        seriesCover: 'poster.jpg',
        absoluteUrl: (raw) => raw,
      );
      expect(resolver.hasAnyImage, isTrue);
      expect(resolver.urlFor(3), 'poster.jpg');
      expect(resolver.urlFor(0), 'poster.jpg');
    });

    test('两集各带自己的图时各显示自己的图', () {
      final resolver = EpisodeStillResolver(
        episodes: [
          ep(0, pic: 'a.jpg'),
          ep(1, pic: 'b.jpg'),
        ],
        absoluteUrl: (raw) => raw,
      );
      expect(resolver.hasAnyImage, isTrue);
      expect(resolver.urlFor(0), 'a.jpg');
      expect(resolver.urlFor(1), 'b.jpg');
    });

    test('一集都取不到图时不切版式', () {
      final resolver = EpisodeStillResolver(episodes: [ep(0), ep(1)]);
      expect(resolver.hasAnyImage, isFalse);
      expect(resolver.urlFor(0), '');
      // 越界不抛，返回空。
      expect(resolver.urlFor(99), '');
    });
  });

  test('目录行里的 pic / img 都读成集图', () {
    expect(
      Chapter.fromRaw({
        'item_id': '1',
        'title': '第1集',
        'pic': 'https://x/1.jpg',
      }).pic,
      'https://x/1.jpg',
    );
    expect(
      Chapter.fromRaw({
        'item_id': '2',
        'title': '第2集',
        'img': 'https://x/2.jpg',
      }).pic,
      'https://x/2.jpg',
    );
    expect(Chapter.fromRaw({'item_id': '3', 'title': '第3集'}).pic, '');
  });

  testWidgets('剧照网格按集出瓦片，点哪集回调哪集', (tester) async {
    final episodes = [for (var i = 0; i < 6; i++) ep(i)];
    final resolver = EpisodeStillResolver(
      episodes: episodes,
      seriesStills: const ['s1.jpg', 's2.jpg'],
      seriesCover: 'cover.jpg',
      absoluteUrl: (raw) => raw,
    );
    final selected = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EpisodeStillGrid(
              order: const [0, 1, 2, 3, 4, 5],
              resolver: resolver,
              currentIndex: 0,
              watched: const {2},
              onSelect: selected.add,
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
    expect(find.byKey(const ValueKey('series-episode-0')), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('series-episode-still-grid')),
      const Offset(-500, 0),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('series-episode-5')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('series-episode-3')));
    await tester.pump();
    expect(selected, [3]);
  });

  testWidgets('开关打开走剧照网格，关掉回集名小格', (tester) async {
    final episodes = [for (var i = 0; i < 4; i++) ep(i)];
    final resolver = EpisodeStillResolver(
      episodes: episodes,
      seriesStills: const ['s1.jpg', 's2.jpg'],
      seriesCover: 'cover.jpg',
      absoluteUrl: (raw) => raw,
    );

    Future<void> pumpSection() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeriesDetailEpisodes(
                episodes: episodes,
                currentIndex: 0,
                watched: const {},
                initialRange: 0,
                pageSize: 50,
                statusText: '共4集',
                hasRelatedSeries: false,
                onOpenRelatedSeries: () {},
                loading: false,
                failed: false,
                onRetry: () {},
                onSelect: (_) {},
                stillResolver: resolver,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    EpisodeStillPreferences.instance.showStills.value = true;
    await pumpSection();
    expect(
      find.byKey(const ValueKey('series-episode-still-grid')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('series-episode-grid')), findsNothing);

    // 剧照版式下「点第 N 集」必须还是同一件事：回调下标不能错位。
    final picked = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SeriesDetailEpisodes(
              episodes: episodes,
              currentIndex: 0,
              watched: const {},
              initialRange: 0,
              pageSize: 50,
              statusText: null,
              hasRelatedSeries: false,
              onOpenRelatedSeries: () {},
              loading: false,
              failed: false,
              onRetry: () {},
              onSelect: picked.add,
              stillResolver: resolver,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('series-episode-2')));
    await tester.pump();
    expect(picked, [2]);

    EpisodeStillPreferences.instance.showStills.value = false;
    await pumpSection();
    expect(
      find.byKey(const ValueKey('series-episode-still-grid')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('series-episode-grid')), findsOneWidget);
  });

  testWidgets('没有剧照器时保持集名小格', (tester) async {
    final episodes = [for (var i = 0; i < 3; i++) ep(i)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SeriesDetailEpisodes(
              episodes: episodes,
              currentIndex: 0,
              watched: const {},
              initialRange: 0,
              pageSize: 50,
              statusText: null,
              hasRelatedSeries: false,
              onOpenRelatedSeries: () {},
              loading: false,
              failed: false,
              onRetry: () {},
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('series-episode-grid')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('series-episode-still-grid')),
      findsNothing,
    );
  });

  group('第一帧截帧（12.69）', () {
    test('TMDB 集图优先于第一帧，第一帧优先于封面池', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0), ep(1), ep(2)],
        seriesCover: 'cover.jpg',
        tmdbStills: const {0: 'https://img/tmdb0.jpg'},
        frameFiles: const {0: '/tmp/f0.jpg', 1: '/tmp/f1.jpg'},
        captureEnabled: true,
      );
      expect(resolver.urlFor(0), 'https://img/tmdb0.jpg');
      expect(resolver.urlFor(1), '/tmp/f1.jpg');
      expect(resolver.urlFor(2), 'cover.jpg');
    });

    test('只有封面时仍需截帧，封面不冒充真剧照挡触发', () {
      final resolver = EpisodeStillResolver(
        episodes: [ep(0), ep(1, pic: 'own.jpg')],
        seriesCover: 'cover.jpg',
        tmdbStills: const {},
        captureEnabled: true,
      );
      expect(resolver.urlFor(0), 'cover.jpg');
      expect(resolver.needsFrame(0), isTrue);
      expect(resolver.needsFrame(1), isFalse);
      expect(resolver.hasAnyImage, isTrue);
    });

    test('播放线路集名解析集号', () {
      expect(episodeNumberFromTitle('播放线路 1-01'), 1);
      expect(episodeNumberFromTitle('播放线路 1-08'), 8);
      expect(episodeNumberFromTitle('线路2_03'), 3);
    });
  });
}
