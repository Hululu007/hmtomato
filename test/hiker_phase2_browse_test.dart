// 二期壳内一体化 widget 断言：
// - 壳标准网格（DramaSiteGrid）挂海阔客户端直接出卡，不推页面；
// - 点卡进的详情页就是内置站用的同一个 SeriesDetailPage 组件、
//   同一条装配路径（directoryLoader / siteDetailLoader /
//   contentLoader），进页自动起播经 contentLoader 把 lazy 线路
//   解析成直链。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/models/playlet_comment.dart';
import 'package:fqapp/models/series_detail.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/shelf_store.dart';
import 'package:fqapp/widgets/home/drama_site_grid.dart';

import 'support/controlled_player.dart';
import 'support/fakes.dart';
import 'support/series_detail_fixtures.dart';

String _fixtureJson() =>
    File('test/fixtures/hiker_phase2_hongguo.json').readAsStringSync();

/// 与客户端测试同口径的罐头执行器（目录/详情两面）。
class _FakeEval {
  static const catalogItems = [
    {
      'title': '狂龙出山',
      'pic': 'https://img.example.com/p1.jpg',
      'desc': '更新至12集',
      'url': 'https://api.example.com/detail/1',
      'col_type': 'movie_3',
    },
    {
      'title': '凤归九霄',
      'pic': 'https://img.example.com/p2.jpg',
      'desc': '全24集',
      'url': 'https://api.example.com/detail/2',
      'col_type': 'movie_3',
    },
  ];

  static const detailItems = [
    {
      'title': '狂龙出山',
      'pic': 'https://img.example.com/p1.jpg',
      'desc': '更新至12集',
      'url': 'https://api.example.com/detail/1',
      'col_type': 'movie_1_vertical_pic_blur',
    },
    {'title': '都市赘婿逆袭成龙。', 'col_type': 'rich_text'},
    {'title': '播放线路：云播', 'col_type': 'text_1', 'url': ''},
    {
      'title': '第1集',
      'url':
          'https://api.example.com/play/101@lazyRule=.js:'
          '(function(){/*HKFIX_LAZY*/return input;})()',
      'col_type': 'text_2',
    },
    {
      'title': '第2集',
      'url': 'https://cdn.example.com/v/2.m3u8',
      'col_type': 'text_2',
    },
  ];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    Map<String, dynamic> envelope(List<dynamic> items) => {
      '__hkEnvelope': 1,
      'vars': <String, dynamic>{},
      'items': items,
    };
    if (script.contains('HKFIX_LAZY')) {
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'lazy': 'https://cdn.example.com/play/1.m3u8',
      };
    }
    if (script.contains('##dushi##')) return envelope(catalogItems);
    return envelope(detailItems);
  }
}

HaikuoSiteContentClient _client() {
  final program = HaikuoCodec.parseText(_fixtureJson()).single;
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: _FakeEval().call,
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
    hiveDir = await Directory.systemTemp.createTemp('hiker_phase2_ui');
    Hive.init(hiveDir.path);
    await ShelfStore.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveDir.existsSync()) await hiveDir.delete(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 封面图走 flutter_cache_manager，它要 path_provider 的目录：
    // 测试里指到 hive 临时目录，免得 MissingPluginException 把
    // 详情页的异步链打断（图本身取不到会走占位，不影响断言）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => hiveDir.path,
        );
  });

  testWidgets('壳标准网格直接出海阔站卡片，不发生页面 push', (tester) async {
    final client = _client();
    // 手机量级画布：默认 800×600 下卡片文字列会溢出（与生产
    // 真机宽对齐后不溢出）。
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      hostPage(
        Scaffold(
          // DramaSiteGrid 是 sliver 形态（生产里嵌在首页的
          // CustomScrollView 里），测试同形态装配。
          body: CustomScrollView(
            slivers: [
              DramaSiteGrid(
                siteId: 'hiker:fixture',
                categoryId: 'dushi',
                gridWidth: 1080,
                client: client,
              ),
            ],
          ),
        ),
      ),
    );
    await _until(tester, () => find.text('狂龙出山').evaluate().isNotEmpty);
    expect(find.text('狂龙出山'), findsWidgets);
    expect(find.text('凤归九霄'), findsWidgets);
    expect(find.byType(DramaSiteGrid), findsOneWidget);
    expect(
      find.byType(SeriesDetailPage),
      findsNothing,
      reason: '浏览面就是当前页换内容，不许另推规则页',
    );
  });

  testWidgets('详情页是标准 SeriesDetailPage，数据由规则供、起播走壳解析', (
    tester,
  ) async {
    final client = _client();
    final item = (await client.catalog('dushi', 1)).items.first;
    final resolvedUrls = <String>[];
    final players = <ControlledNativePlayer>[];

    DramaSiteDetail? cachedDetail;
    Future<DramaSiteDetail> loadDetail() async =>
        cachedDetail ??= await client.detail(item.id);
    // 先把详情数据备好再进页：详情页的进页自动播有条时序门
    // （历史读完时目录必须已就位，迟到则自动播让位给在线搜线
    // 兜底——生产代码口径，见 _maybeEntryAutoPlay）。规则详情
    // 经脚本求值天然比本地历史慢，测试里先行取好，对齐生产中
    // 点卡前数据已就绪的常态；断言目标（同组件/同装配/起播经
    // contentLoader 解析）不变。
    await loadDetail();

    await tester.pumpWidget(
      hostPage(
        // 与 openDramaSiteItem 的影视分支同一套装配（同组件、同
        // 加载器形状）：规则只供数据，页面只有这一个标准页。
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

    // 进页自动起播第一集：lazy 线路经规则客户端解析成直链。
    await _until(tester, () => resolvedUrls.isNotEmpty);
    expect(resolvedUrls, contains('https://cdn.example.com/play/1.m3u8'));

    // 简介与选集都由规则详情供给、渲染在标准页里（在钉顶播放器
    // 下方的滚动区里，拖动让它们露出来再断言；文本按包含匹配，
    // 免得标签前缀/集名后缀让精确匹配落空）。
    Future<void> reveal(Finder finder) async {
      for (var i = 0; i < 12 && finder.evaluate().isEmpty; i++) {
        await tester.drag(
          find.byKey(const ValueKey('series-detail-content')),
          const Offset(0, -500),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await reveal(find.textContaining('都市赘婿逆袭成龙'));
    expect(find.textContaining('都市赘婿逆袭成龙'), findsWidgets);
    // 选集渲染口径：标准页的集格只画序号（episodeTileLabel），
    // 集数文案在头区「共 N 集 · 当前第 X 集」——两处都对上才算
    // 规则供的选集真进了标准页。
    await reveal(find.byKey(const ValueKey('film-detail-episode-count')));
    final countText = tester.widget<Text>(
      find.byKey(const ValueKey('film-detail-episode-count')),
    );
    expect(countText.data, contains('共 2 集'));
    expect(find.text('1'), findsWidgets);
    expect(find.text('2'), findsWidgets);
    // 收尾拆树，免得页内异步（封面缓存等）在测试结束后才完成
    // 被记成「测试后异常」（仓内详情页测试的同款收尾）。
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
