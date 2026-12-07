// 规则自带 UI：条目级 col_type 混排（2026-12-07 用户令「前面没做的也
// 要做」）。
//
// 海阔的 col_type 官方语义是条目级的：同一次输出里可以既有 banner、
// 又有三列网格、接着几条单列横条和纯文字行。以前的壳只认规则级
// col_type，一律画成一个网格，混排站全被压成小方块、banner 也被裁。
// 这里断言：混排打开后，四种版式各按自己的样子出，条目一条不少。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/widgets/home/drama_site_grid.dart';

/// 假客户端：首页固定吐一份混排列表。
class _MixedClient extends DramaSiteContentClient {
  _MixedClient();

  @override
  Future<DramaSiteCatalogPage> catalog(
    String categoryId,
    int page,
  ) async => DramaSiteCatalogPage(
    items: const [
      DramaSiteItem(
        id: 'b1',
        title: '横幅大片',
        cover: '',
        colType: 'banner',
      ),
      DramaSiteItem(id: 'g1', title: '网格一号', cover: '', colType: 'movie_3'),
      DramaSiteItem(id: 'g2', title: '网格二号', cover: '', colType: 'movie_3'),
      DramaSiteItem(
        id: 'r1',
        title: '横条一号',
        cover: '',
        remark: '全24集',
        colType: 'movie_1_left_pic',
      ),
      DramaSiteItem(id: 't1', title: '纯文字一行', cover: '', colType: 'text_2'),
    ],
    hasMore: false,
  );

  @override
  Future<List<DramaSiteCategory>> categories() async => [
    DramaSiteCategory('all', '全部'),
  ];

  @override
  Future<DramaSiteDetail> detail(String seriesId) async =>
      DramaSiteDetail(id: seriesId, title: seriesId, cover: '', episodes: const []);

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async =>
      DramaPlaySource(url: '');
}

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark),
  home: Scaffold(body: CustomScrollView(slivers: [child])),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('混排：banner / 网格 / 横条 / 文字行各按自己的样子出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _host(
        DramaSiteGrid(
          siteId: 'hiker:mixed',
          categoryId: 'all',
          gridWidth: 1080,
          columns: 3,
          showFilterBar: false,
          mixedLayout: true,
          client: _MixedClient(),
        ),
      ),
    );
    await _settle(tester);

    // 四种版式都在。
    expect(find.byKey(const ValueKey('mixed-banner-b1')), findsOneWidget);
    expect(find.byKey(const ValueKey('mixed-row-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('mixed-text-t1')), findsOneWidget);
    expect(find.text('横幅大片'), findsOneWidget);
    expect(find.text('网格一号'), findsOneWidget);
    expect(find.text('横条一号'), findsOneWidget);
    expect(find.text('全24集'), findsOneWidget);
    expect(find.text('纯文字一行'), findsOneWidget);

    // banner 是全宽通栏：宽度接近屏宽减两侧留白，比三列网格的单卡宽。
    final bannerWidth = tester
        .getSize(find.byKey(const ValueKey('mixed-banner-b1')))
        .width;
    expect(bannerWidth, greaterThan(1080 * 0.85));
  });

  testWidgets('不打开混排：同一份数据照旧走三列网格（行为不变）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _host(
        DramaSiteGrid(
          siteId: 'hiker:mixed',
          categoryId: 'all',
          gridWidth: 1080,
          columns: 3,
          showFilterBar: false,
          client: _MixedClient(),
        ),
      ),
    );
    await _settle(tester);

    expect(find.byKey(const ValueKey('mixed-banner-b1')), findsNothing);
    expect(find.byKey(const ValueKey('mixed-row-r1')), findsNothing);
    // 网格照旧把五条都当卡片出（老行为）。
    expect(find.text('横幅大片'), findsOneWidget);
  });
}
