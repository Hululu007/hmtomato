// 网盘入口对齐主聊多媒体版（xiuxian_wangpan_entry_20261128）：
// 1) 首页分类行：网盘不再是横滑末位一档，钉在右端固定显示，
//    不横滑就能看到、点到；行内不出现第二个网盘。
// 2) 网盘多媒体主体：未登录空态、登录态海报墙、文件夹下钻、
//    点视频走打开链、网盘源切换、番号封面补刮。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/cloud_drive_client.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/cloud_drive_models.dart';
import 'package:fqapp/cloud_drive/cloud_multimedia_body.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/widgets/home/home_tab_bar.dart';

/// 假网关：按 (source, category, query) 记账并回夹具页。
class _FakeGateway implements CloudCatalogGateway {
  _FakeGateway(this.pages);

  /// key: `source|category|query` → 页；缺省回空页。
  final Map<String, CatalogPage> pages;
  final List<({String source, String category, String query})> calls = [];

  @override
  Future<CatalogPage> catalog({
    required String source,
    required int page,
    required String query,
    required String category,
  }) async {
    calls.add((source: source, category: category, query: query));
    return pages['$source|$category|$query'] ?? CatalogPage(const []);
  }

  @override
  Future<DramaDetail> detail(Drama drama) => throw UnimplementedError();

  @override
  Future<PlaybackPlan> resolve(Drama drama, Episode episode) =>
      throw UnimplementedError();

  @override
  Future<bool> seedFileEntry({
    required String providerId,
    required CloudDriveFile file,
  }) async => false;
}

Drama _folder(String source, String folderId, String title) => Drama(
  id: '$source:folder:$folderId',
  source: source,
  title: title,
  kind: 'folder',
  folderId: folderId,
);

Drama _video(String source, String fileId, String title, {String cover = ''}) =>
    Drama(id: '$source:$fileId', source: source, title: title, cover: cover);

SourceEntry _drive(String providerId, String name) => SourceEntry(
  id: 'cloud:$providerId',
  name: name,
  kind: SourceKind.cloudDrive,
  extra: const {'contentType': 'video'},
);

Widget _barScene({
  required int selectedIndex,
  required ValueChanged<int> onSelect,
}) {
  return MaterialApp(
    home: Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: HomeTabBarDelegate(
              selectedIndex: selectedIndex,
              onSelect: onSelect,
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 200)),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('首页分类行网盘固定入口', () {
    testWidgets('手机宽下网盘整字可见、不必横滑', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_barScene(selectedIndex: 0, onSelect: (_) {}));
      await tester.pumpAndSettle();
      expect(find.text('网盘'), findsOneWidget);
      final rect = tester.getRect(find.text('网盘'));
      // 整字落在屏内：左缘不小于 0、右缘不超过屏宽。
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(390));
      // 其余分类仍在：首档「推荐」可见。
      expect(find.text('推荐'), findsOneWidget);
    });

    testWidgets('点固定网盘钮回全表下标、点其它分类下标不移位', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final selected = <int>[];
      await tester.pumpWidget(
        _barScene(selectedIndex: 0, onSelect: selected.add),
      );
      await tester.pumpAndSettle();
      final panIndex = homeCategories.indexWhere(
        (c) => c.label == panHomeCategoryLabel,
      );
      await tester.tap(find.text('网盘'));
      expect(selected, [panIndex]);
      await tester.tap(find.text('短剧'));
      expect(selected, [panIndex, 2]);
    });

    testWidgets('网盘选中态落在固定钮上', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final panIndex = homeCategories.indexWhere(
        (c) => c.label == panHomeCategoryLabel,
      );
      await tester.pumpWidget(
        _barScene(selectedIndex: panIndex, onSelect: (_) {}),
      );
      await tester.pumpAndSettle();
      double fontSizeOf(String label) {
        final styles = tester.widgetList<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        );
        return styles.first.style.fontSize ?? 0;
      }

      // 选中字号大于未选中（条带既有口径：17/15）。
      expect(fontSizeOf('网盘'), greaterThan(fontSizeOf('推荐')));
    });
  });

  group('网盘多媒体主体', () {
    // 后台队列的 30 秒周期定时器在用例收尾时停掉，否则
    // flutter_test 以 pending timer 判失败（79 底版本就有的
    // 既有失败；resetForTest 由重启丢失批补上）。
    tearDown(PanScrapeAutoBootstrap.resetForTest);

    Widget scene(CloudMultimediaBody body) {
      return MaterialApp(home: Scaffold(body: body));
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('未登录：空态提示去设置登录，首页无登入口', (tester) async {
      await tester.pumpWidget(
        scene(CloudMultimediaBody(driveEntries: () => const [])),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('pan-multimedia-empty')), findsOneWidget);
      expect(find.text('还没有登录任何网盘'), findsOneWidget);
      expect(find.textContaining('设置 → 网盘'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pan-multimedia-login-button')),
        findsNothing,
      );
      PanScrapeAutoBootstrap.resetForTest();
      await tester.pump(const Duration(seconds: 1));
      PanScrapeAutoBootstrap.resetForTest();
    });

    testWidgets('网盘首页只留轮播：无进度/chip/搜索/切换/最近加入/分类', (tester) async {
      final gateway = _FakeGateway({
        'cloud:pan115||': CatalogPage([
          _video('cloud:pan115', 'f1', '某部电影.mkv'),
        ]),
      });
      await tester.pumpWidget(
        scene(
          CloudMultimediaBody(
            driveEntries: () => [_drive('pan115', '115网盘')],
            clientFactory: (id) =>
                CloudDriveContentClient(providerId: id, gateway: gateway),
            coverFetcher: (_) async => '',
            metadataFetcher:
                ({required String title, String? year, String? typeHint}) async =>
                    null,
          ),
        ),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('pan-multimedia-search')), findsNothing);
      expect(find.byKey(const ValueKey('pan-multimedia-view-folder')), findsNothing);
      expect(find.byKey(const ValueKey('pan-multimedia-view-wall')), findsNothing);
      expect(find.byKey(const ValueKey('pan-multimedia-scrape-settings')), findsNothing);
      expect(find.byKey(const ValueKey('pan-multimedia-manage')), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '全部网盘'), findsNothing);
      expect(find.text('最近加入'), findsNothing);
      expect(find.text('搜索网盘视频'), findsNothing);
    });

    testWidgets('轮播点视频直达打开链，不跳文件夹', (tester) async {
      final gateway = _FakeGateway({
        'cloud:pan115||': CatalogPage([
          _video('cloud:pan115', 'f1', 'ABC-123 某作品.mkv'),
        ]),
      });
      final opened = <({String siteId, DramaSiteItem item})>[];
      await tester.pumpWidget(
        scene(
          CloudMultimediaBody(
            driveEntries: () => [_drive('pan115', '115网盘')],
            clientFactory: (id) =>
                CloudDriveContentClient(providerId: id, gateway: gateway),
            scrapeSettings: PanScrapeDefaults.settings.copyWith(
              autoScrape: true,
            ),
            coverFetcher: (_) async => 'https://img.example/ABC-123.jpg',
            metadataFetcher:
                ({required String title, String? year, String? typeHint}) async =>
                    null,
            onOpenItem: (context, siteId, item) =>
                opened.add((siteId: siteId, item: item)),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('ABC-123 某作品.mkv'), findsWidgets);
      await tester.tap(find.text('ABC-123 某作品.mkv').first);
      await settle(tester);
      expect(opened, hasLength(1));
      expect(opened.single.siteId, 'cloud:pan115');
      expect(opened.single.item.id, 'cloud:pan115:f1');
      expect(find.byKey(const ValueKey('pan-multimedia-back')), findsNothing);
    });

    testWidgets('轮播点刮削文件夹直达详情，不下钻文件夹浏览', (tester) async {
      final gateway = _FakeGateway({
        'cloud:pan115||': CatalogPage([
          _folder('cloud:pan115', 'fld1', 'ABC-123 作品夹'),
        ]),
      });
      final opened = <({String siteId, DramaSiteItem item})>[];
      await tester.pumpWidget(
        scene(
          CloudMultimediaBody(
            driveEntries: () => [_drive('pan115', '115网盘')],
            clientFactory: (id) =>
                CloudDriveContentClient(providerId: id, gateway: gateway),
            scrapeSettings: PanScrapeDefaults.settings.copyWith(
              autoScrape: true,
            ),
            coverFetcher: (_) async => 'https://img.example/ABC-123.jpg',
            metadataFetcher:
                ({required String title, String? year, String? typeHint}) async =>
                    null,
            onOpenItem: (context, siteId, item) =>
                opened.add((siteId: siteId, item: item)),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('ABC-123 作品夹'), findsWidgets);
      await tester.tap(find.text('ABC-123 作品夹').first);
      await settle(tester);
      expect(opened, hasLength(1));
      expect(opened.single.siteId, 'cloud:pan115');
      // 详情 id 是引擎 dramaId 形，不是 folder: 下钻形。
      expect(opened.single.item.id, 'pan115:fld1');
      expect(find.byKey(const ValueKey('pan-multimedia-back')), findsNothing);
    });
  });
}
