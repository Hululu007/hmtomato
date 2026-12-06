// 同病自查·播放器接入实证（2026-12-05，追加问「自带播放器是不是
// 没有接进来」）：与 openDramaSiteItem 影视分支同一套装配
// （SeriesDetailPage＋directoryLoader/siteDetailLoader/
// contentLoader→client.playSource、playerFactory 注入受控假播放器
// ——生产缺省就是 NativePlayer→fqapp/native_player 通道→安卓侧
// 真 ExoPlayer，与其他站共用同一台），断言两头：
// - 有地址（lazy 解析出 m3u8）：地址真交到播放器 create；
// - 没地址（正片是播放页网址、壳内解析不出）：错误层中文落屏、
//   播放器一台都不许建——不是黑屏转圈，更不是把网页喂给播放器。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/models/playlet_comment.dart';
import 'package:fqapp/models/series_detail.dart';
import 'package:fqapp/pages/series_detail_page.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/shelf_store.dart';

import 'support/controlled_player.dart';
import 'support/fakes.dart';
import 'support/series_detail_fixtures.dart';

HaikuoProgram _program() {
  final rawJson = jsonEncode({
    'title': '播放自查站',
    'type': 'video',
    'url': 'hiker://empty',
    'col_type': 'movie_3',
    'class_name': '全部',
    'class_url': 'all',
    'find_rule': 'js:setResult([]);',
    'detail_find_rule': 'js:setResult([]);',
    'search_url': 'hiker://empty?wd=**',
  });
  return HaikuoProgram(
    id: HaikuoProgram.makeId('播放自查站', rawJson),
    name: '播放自查站',
    rawJson: rawJson,
  );
}

/// 详情条目由 [episodes] 参数化：单集详情页，进页自动起播第一集。
HaikuoSiteContentClient _client(List<Map<String, dynamic>> episodes) {
  final program = _program();
  final detailItems = [
    {
      'title': '真视频甲',
      'pic': 'https://img.example.com/poster.jpg',
      'url': 'https://xsb.example.com/index.php/vod/detail/id/1001.html',
      'col_type': 'movie_1_vertical_pic_blur',
    },
    {'title': '播放线路：默认', 'col_type': 'text_1', 'url': ''},
    ...episodes,
  ];
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: (script, {int timeoutMs = 30000}) async {
      if (script.contains('HKFIX_LAZY')) {
        return {
          '__hkEnvelope': 1,
          'vars': <String, dynamic>{},
          'lazy': 'https://cdn.example.com/play/1001.m3u8',
        };
      }
      return {
        '__hkEnvelope': 1,
        'vars': <String, dynamic>{},
        'items': detailItems,
      };
    },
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
    hiveDir = await Directory.systemTemp.createTemp('hiker_samecheck_ui');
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

  Future<List<ControlledNativePlayer>> pumpDetail(
    WidgetTester tester,
    HaikuoSiteContentClient client,
  ) async {
    const itemId = 'https://xsb.example.com/index.php/vod/detail/id/1001.html';
    final players = <ControlledNativePlayer>[];
    DramaSiteDetail? cachedDetail;
    Future<DramaSiteDetail> loadDetail() async =>
        cachedDetail ??= await client.detail(itemId);
    await loadDetail();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      hostPage(
        SeriesDetailPage(
          seriesId: itemId,
          kind: 'video',
          title: '真视频甲',
          cover: 'https://img.example.com/poster.jpg',
          inlineVideoPlayback: true,
          historyStore: MemoryReaderStore(),
          initialDetail: const SeriesDetail(
            seriesId: itemId,
            title: '真视频甲',
            cover: 'https://img.example.com/poster.jpg',
            episodeLabel: '',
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
          contentLoader: (vid, tab) async {
            final raw = await client.playSource(
              DramaSiteEpisode(videoId: vid, title: '', seriesId: itemId),
            );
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
    return players;
  }

  testWidgets('有地址：lazy 解析出的 m3u8 真交到（壳自带）播放器 create', (tester) async {
    final client = _client([
      {
        'title': '正片',
        'url':
            'https://xsb.example.com/play/1001@lazyRule=.js:'
            '(function(){/*HKFIX_LAZY*/return input;})()',
        'col_type': 'text_2',
      },
    ]);
    final players = await pumpDetail(tester, client);
    await _until(
      tester,
      () => players.any(
        (p) =>
            p.calls.contains('create:https://cdn.example.com/play/1001.m3u8'),
      ),
    );
    expect(
      players.expand((p) => p.calls),
      contains('create:https://cdn.example.com/play/1001.m3u8'),
      reason: '取址→详情页 contentLoader→内联会话→播放器 create 全链贯通',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('没地址：正片是播放页网址——中文错误层落屏、播放器不建、不转圈', (tester) async {
    final client = _client([
      {
        'title': '正片',
        'url':
            'https://xsb.example.com/index.php/vod/play/id/1001/sid/1/nid/1.html',
        'col_type': 'text_2',
      },
    ]);
    final players = await pumpDetail(tester, client);
    await _until(
      tester,
      () => find.textContaining('加载失败').evaluate().isNotEmpty,
    );
    expect(
      find.textContaining('加载失败'),
      findsWidgets,
      reason: '解析不出要落中文错误层，不许黑屏一直转圈',
    );
    expect(
      players.expand((p) => p.calls).where((c) => c.startsWith('create:')),
      isEmpty,
      reason: '没地址就不许建播放器，更不许把播放页网址喂给播放器',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
