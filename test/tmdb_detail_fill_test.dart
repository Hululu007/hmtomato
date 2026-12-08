import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/models/playlet_comment.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/services/shelf_store.dart';
import 'package:fqapp/services/episode_still_preferences.dart';
import 'package:fqapp/services/tmdb_detail_fill.dart';
import 'package:fqapp/tmdb/tmdb_config.dart';
import 'package:fqapp/tmdb/tmdb_metadata.dart';
import 'package:fqapp/tmdb/tmdb_service.dart';
import 'package:fqapp/widgets/series_detail/series_detail_episode_stills.dart';
import 'package:fqapp/widgets/series_detail/series_detail_episodes.dart';

import 'support/fakes.dart';
import 'support/series_detail_fixtures.dart';

class _FakeTmdbClient extends http.BaseClient {
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    final path = request.url.path;
    final Map<String, dynamic> body;
    if (path == '/3/search/multi') {
      body = {
        'results': [
          {
            'id': 42,
            'media_type': 'tv',
            'name': '此刻的生活',
            'original_name': '此刻的生活',
            'first_air_date': '2026-01-01',
            'overview': '搜索简介',
            'poster_path': '/poster.jpg',
            'backdrop_path': '/backdrop.jpg',
            'vote_average': 9.0,
            'origin_country': ['CN'],
          },
          {
            'id': 43,
            'media_type': 'movie',
            'title': '此刻的生活',
            'release_date': '2025-01-01',
            'vote_average': 7.0,
          },
        ],
      };
    } else if (path == '/3/tv/42') {
      body = {
        'overview': 'TMDB 简介',
        'poster_path': '/poster.jpg',
        'backdrop_path': '/backdrop.jpg',
        'vote_average': 9.0,
        'origin_country': ['CN'],
        'genres': [
          {'name': '剧情'},
        ],
        'seasons': [
          {'season_number': 1},
        ],
        'credits': {
          'cast': [
            {'name': '演员甲', 'character': '陈岩', 'profile_path': '/cast.jpg'},
          ],
        },
        'images': {
          'backdrops': [
            {'file_path': '/still-pool.jpg'},
          ],
        },
      };
    } else if (path == '/3/tv/42/season/1') {
      body = {
        'episodes': [
          {
            'season_number': 1,
            'episode_number': 1,
            'name': '陈岩成功结识邓岚',
            'still_path': '/ep1.jpg',
            'runtime': 47,
          },
          {
            'season_number': 1,
            'episode_number': 2,
            'name': '王淑娟登场',
            'still_path': '/ep2.jpg',
            'runtime': 46,
          },
        ],
      };
    } else {
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('tmdb-detail-page-test-');
    Hive.init(directory.path);
    await ShelfStore.instance.init();
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EpisodeStillPreferences.instance.resetForTest();
    await ShelfStore.instance.clear();
  });

  test('无用户 key 走内置池刮削，成人内容不刮削，失败降级为 null', () async {
    var metadataCalls = 0;
    final noKey = TmdbDetailFillService(
      configLoader: () async => const TmdbConfig(),
      metadataLoader:
          ({required title, year, typeHint, required config}) async {
            metadataCalls++;
            return null;
          },
    );
    // 2026-12-08 免填定版：无用户 key 也走内置默认池发起刮削，
    // loader 无果时降级 null。
    expect(await noKey.load(title: '此刻的生活', episodeCount: 2), isNull);
    expect(metadataCalls, 1);
    metadataCalls = 0;

    final adult = TmdbDetailFillService(
      configLoader: () async => const TmdbConfig(apiKey: 'test-key'),
      metadataLoader:
          ({required title, year, typeHint, required config}) async {
            metadataCalls++;
            return null;
          },
    );
    expect(await adult.load(title: '🔞Jable', episodeCount: 2), isNull);
    expect(
      await adult.load(title: '普通标题', episodeCount: 2, adult: true),
      isNull,
    );
    expect(metadataCalls, 0);

    final failing = TmdbDetailFillService(
      configLoader: () async => const TmdbConfig(apiKey: 'bad-key'),
      metadataLoader:
          ({required title, year, typeHint, required config}) async {
            throw const TmdbConnectionException('invalid', invalidKey: true);
          },
    );
    expect(await failing.load(title: '此刻的生活', episodeCount: 2), isNull);
  });

  test('匹配按年份和类型，详情字段与集卡组装完整', () async {
    final client = _FakeTmdbClient();
    final prefs = await SharedPreferences.getInstance();
    final service = TmdbService(
      client: client,
      prefsProvider: () async => prefs,
    );
    final fillService = TmdbDetailFillService(
      configLoader: () async => const TmdbConfig(apiKey: 'test-key'),
      metadataLoader: ({required title, year, typeHint, required config}) =>
          service.fetchMetadata(
            title: title,
            year: year,
            typeHint: typeHint,
            config: config,
            prefs: prefs,
          ),
    );

    final fill = await fillService.load(
      title: '此刻的生活',
      year: '2026',
      category: '电视剧',
      episodeCount: 2,
    );
    expect(fill, isNotNull);
    expect(fill!.metadata.mediaType, 'tv');
    expect(fill.metadata.voteAverage, 9.0);
    expect(fill.metadata.originCountries, ['CN']);
    expect(fill.metadata.genres, ['剧情']);
    expect(fill.metadata.cast.single.character, '陈岩');
    expect(fill.backdropUrls.single, contains('/w780/still-pool.jpg'));
    expect(fill.episodeStillsFor(['第1集', '第2集'])[0], contains('/w500/ep1.jpg'));
    final meta = fill.episodeMetaFor(['第2集', '第1集']);
    expect(meta[0]?.name, '王淑娟登场');
    expect(
      tmdbEpisodeCardTitle(index: 0, sourceTitle: '第1集', episode: meta[1]),
      '第1集 · 陈岩成功结识邓岚',
    );
    expect(tmdbEpisodeCardSubtitle(index: 0, episode: meta[1]), '47分钟 · 第1集');

    final requestsAfterFirst = client.requests;
    final cached = await fillService.load(
      title: '此刻的生活',
      year: '2026',
      category: '电视剧',
      episodeCount: 2,
    );
    expect(cached?.metadata.tmdbId, 42);
    expect(client.requests, requestsAfterFirst);
  });

  testWidgets('选集剧照横滚卡显示集标题时长，正序与方块可切换', (tester) async {
    final episodes = [
      for (var i = 0; i < 3; i++)
        Chapter(itemId: 'e$i', title: '第${i + 1}集', volumeName: ''),
    ];
    final resolver = EpisodeStillResolver(
      episodes: episodes,
      tmdbStills: const {
        0: 'https://example.invalid/ep1.jpg',
        1: 'https://example.invalid/ep2.jpg',
        2: 'https://example.invalid/ep3.jpg',
      },
    );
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
              statusText: '共3集',
              hasRelatedSeries: false,
              onOpenRelatedSeries: () {},
              loading: false,
              failed: false,
              onRetry: () {},
              onSelect: (_) {},
              stillResolver: resolver,
              episodeMeta: const {
                0: TmdbEpisode(episodeNumber: 1, name: '陈岩成功结识邓岚', runtime: 47),
                1: TmdbEpisode(episodeNumber: 2, name: '王淑娟登场', runtime: 46),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('正序'), findsOneWidget);
    expect(find.text('方块'), findsOneWidget);
    expect(find.text('第1集 · 陈岩成功结识邓岚'), findsOneWidget);
    expect(find.text('47分钟 · 第1集'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('series-episode-still-grid')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('series-episode-reverse')));
    await tester.pump();
    expect(find.text('倒序'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('series-episode-layout')));
    await tester.pump();
    expect(find.text('列表'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('series-episode-still-grid')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('series-episode-grid')), findsOneWidget);
  });

  testWidgets('详情页显示年份地区胶囊、TMDB 评分、简介回填与演员阵容', (tester) async {
    final episodes = [
      Chapter(itemId: 'e0', title: '第1集', volumeName: ''),
      Chapter(itemId: 'e1', title: '第2集', volumeName: ''),
    ];
    await tester.pumpWidget(
      hostPage(
        SeriesDetailPage(
          seriesId: 'film-tmdb',
          historyStore: MemoryReaderStore(),
          title: '此刻的生活',
          episodes: episodes,
          inlineVideoPlayback: false,
          seriesLoader: (_) async => seriesDetailFixture(episodeCount: 2),
          siteDetailLoader: (_) async => const FilmSiteDetail(
            extra: {'year': '2026', 'area': '内地', 'category': '电视剧'},
          ),
          commentLoader: (_) async => const PlayletCommentPage(),
          tmdbDetailLoader: () async => const TmdbDetailFill(
            config: TmdbConfig(apiKey: 'test-key'),
            metadata: TmdbMetadata(
              tmdbId: 42,
              mediaType: 'tv',
              title: '此刻的生活',
              year: '2026',
              overview: 'TMDB 回填简介',
              voteAverage: 9,
              originCountries: ['CN'],
              cast: [TmdbCastMember(name: '演员甲', character: '陈岩')],
              episodes: [
                TmdbEpisode(
                  episodeNumber: 1,
                  name: '陈岩成功结识邓岚',
                  runtime: 47,
                  stillPath: '/ep1.jpg',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(find.byKey(const ValueKey('film-detail-year')), findsOneWidget);
    expect(find.byKey(const ValueKey('film-detail-area')), findsOneWidget);
    expect(find.text('TMDB 9.0'), findsOneWidget);
    expect(find.text('第1集 · 陈岩成功结识邓岚'), findsOneWidget);

    expect(
      find.byKey(const ValueKey('film-detail-tmdb-cast-section')),
      findsOneWidget,
    );
    expect(find.text('演员阵容'), findsOneWidget);
    expect(find.text('演员甲'), findsOneWidget);
    expect(find.text('陈岩'), findsOneWidget);
    expect(find.text('TMDB 回填简介'), findsOneWidget);
  });
}
