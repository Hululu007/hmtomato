// 三期零回落 widget 断言（照用户录屏的反面）：
// - 小汤圆型规则站进壳标准网格出卡，筛选行随规则出（地区/年份/
//   排序），点筛选真回灌请求（组装脚本分段随之变）；
// - 点卡进的详情页就是内置站用的同一个 SeriesDetailPage，进页
//   起播经规则客户端解析，全程没有运行页被 push；
// - 分类层级（一级/二级）在浏览页层级函数口径下成立。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_runner_page.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/models/playlet_comment.dart';
import 'package:fqapp/models/series_detail.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/pages/site_browse_page.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/shelf_store.dart';
import 'package:fqapp/widgets/home/drama_site_grid.dart';

import 'support/controlled_player.dart';
import 'support/fakes.dart';
import 'support/series_detail_fixtures.dart';

String _fixtureJson() =>
    File('test/fixtures/hiker_phase3_tangyuan.json').readAsStringSync();

class _FakeEval {
  final List<String> scripts = [];

  Map<String, dynamic> _envelope(List<dynamic> items) => {
    '__hkEnvelope': 1,
    'vars': <String, dynamic>{},
    'items': items,
  };

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    // 按 MY_URL 与 lazy 块判别（MY_RULE 会带上全部规则代码，
    // 不能按代码标记子串判别）。
    if (script.contains('__HK_LAZY_SET = false')) {
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'lazy': 'https://cdn.example.com/t/2.m3u8',
      };
    }
    if (script.contains('var MY_URL = "https://api.tangyuan.example/detail/')) {
      return _envelope(const [
        {
          'title': '汤圆一号',
          'pic': 'https://img.example.com/t1.jpg',
          'desc': '全20集',
          'url': 'https://api.tangyuan.example/detail/1',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {'title': '逆袭人生。', 'col_type': 'rich_text'},
        {
          'title': '第1集',
          'url': 'https://cdn.example.com/t/1.m3u8',
          'col_type': 'text_2',
        },
        {
          'title': '第2集',
          'url':
              'https://api.tangyuan.example/play/2@lazyRule=.js:'
              '(function(){return input;})()',
          'col_type': 'text_2',
        },
      ]);
    }
    return _envelope(const [
      {
        'title': '汤圆一号',
        'pic': 'https://img.example.com/t1.jpg',
        'desc': '全20集',
        'url': 'https://api.tangyuan.example/detail/1',
        'col_type': 'movie_3',
      },
    ]);
  }
}

HaikuoSiteContentClient _client(_FakeEval fake) {
  final program = HaikuoCodec.parseText(_fixtureJson()).single;
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: fake.call,
    varsStore: HaikuoVarsStore(),
  );
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 60 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Directory hiveDir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('hiker_phase3_ui');
    Hive.init(hiveDir.path);
    await ShelfStore.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveDir.existsSync()) await hiveDir.delete(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => hiveDir.path,
        );
  });

  test('分类层级：浏览页根/子/路径三函数口径成立', () async {
    final client = _client(_FakeEval());
    final cats = await client.categories();
    final roots = browseRoots(cats);
    expect(roots.map((c) => c.name), containsAll(['短剧', '漫剧']));
    final children = browseChildren(cats, 'duanju');
    // 子分类 displayName 按壳口径是完整路径，自身名看 name。
    expect(children.map((c) => c.name), containsAll(['都市', '言情']));
    expect(children.map((c) => c.displayName),
        containsAll(['短剧/都市', '短剧/言情']));
    expect(browsePath(cats, 'duanju/dushi'), ['duanju', 'duanju/dushi']);
  });

  testWidgets('网格出卡＋筛选行随规则出，点筛选回灌请求', (tester) async {
    final fake = _FakeEval();
    final client = _client(fake);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      hostPage(
        Scaffold(
          body: CustomScrollView(
            slivers: [
              DramaSiteGrid(
                siteId: 'hiker:tangyuan',
                categoryId: 'duanju/dushi',
                gridWidth: 1080,
                client: client,
              ),
            ],
          ),
        ),
      ),
    );
    await _until(tester, () => find.text('汤圆一号').evaluate().isNotEmpty);
    expect(find.text('汤圆一号'), findsWidgets);
    // 筛选行由规则数据驱动：地区/年份/排序的选项都在。
    expect(find.text('大陆'), findsWidgets);
    expect(find.text('港台'), findsWidgets);
    expect(find.text('2025'), findsWidgets);
    expect(find.text('最热'), findsWidgets);
    expect(find.byType(HaikuoRunnerPage), findsNothing);

    // 点「港台」：新请求的 MY_URL 分段必须带上 gangtai。
    final before = fake.scripts.length;
    await tester.tap(find.text('港台').first);
    await _until(
      tester,
      () => fake.scripts.length > before &&
          fake.scripts.last.contains('##gangtai'),
    );
    expect(fake.scripts.last, contains('hiker://empty##duanju/dushi##1##new##gangtai'));
  });

  testWidgets('详情页是标准 SeriesDetailPage，起播走壳解析、无运行页', (
    tester,
  ) async {
    final fake = _FakeEval();
    final client = _client(fake);
    final item = (await client.catalog('duanju/dushi', 1)).items.first;
    final resolvedUrls = <String>[];
    final players = <ControlledNativePlayer>[];

    DramaSiteDetail? cachedDetail;
    Future<DramaSiteDetail> loadDetail() async =>
        cachedDetail ??= await client.detail(item.id);
    await loadDetail();

    await tester.pumpWidget(
      hostPage(
        SeriesDetailPage(
          seriesId: item.id,
          kind: 'video',
          title: item.title,
          cover: item.cover,
          inlineVideoPlayback: true,
          historyStore: MemoryReaderStore(),
          initialDetail: SeriesDetail(
            seriesId: item.id,
            title: item.title,
            cover: item.cover,
            episodeLabel: item.remark,
          ),
          directoryLoader: (id) async {
            final loaded = await loadDetail();
            return [
              [
                for (final episode in loaded.episodes)
                  Chapter(
                    itemId: episode.videoId,
                    title: episode.title,
                    volumeName: '',
                  ),
              ],
            ];
          },
          siteDetailLoader: (id) async {
            final loaded = await loadDetail();
            return FilmSiteDetail(
              synopsis: loaded.synopsis,
              extra: loaded.extra,
              stills: loaded.stills,
            );
          },
          commentLoader: (_) async => const PlayletCommentPage(),
          contentLoader: (itemId, tab) async {
            final raw = await client.playSource(
              DramaSiteEpisode(
                videoId: itemId,
                title: '',
                seriesId: item.id,
              ),
            );
            resolvedUrls.add(raw.url);
            return raw.toResponse();
          },
          playerFactory: () {
            final player = ControlledNativePlayer();
            players.add(player);
            return player;
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SeriesDetailPage), findsOneWidget);
    expect(find.byType(HaikuoRunnerPage), findsNothing);

    await _until(tester, () => resolvedUrls.isNotEmpty);
    expect(resolvedUrls, contains('https://cdn.example.com/t/1.m3u8'));
  });
}
