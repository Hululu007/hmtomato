import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/widgets/home_shuffle_rail.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 2026-12-08 用户令的两条：
/// ① 首页「随机推荐」轨道（成人站 + 随机站混排，点卡回 MediaItem）；
/// ② 站点列表每次打开自动定位到当前选中的站（不传 focusSiteId 也生效）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MediaItem item(String id, String title) => MediaItem(
    id: id,
    title: title,
    cover: '',
    author: '',
    badge: '',
    ep: '',
    kind: 'video',
    seriesId: id,
    source: 'engine:site-$id',
  );

  group('首页随机推荐轨道', () {
    testWidgets('有数据时按条出卡，点卡回调同一条', (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                HomeShuffleFilmRail(
                  loader: () async => [item('1', '甲片'), item('2', '乙片')],
                  onOpen: (media) => opened.add(media.id),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('随机推荐'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-shuffle-1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home-shuffle-2')));
      await tester.pump();
      expect(opened, ['2']);
    });

    testWidgets('没有内容时整块不占位（不出现空标题）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                HomeShuffleFilmRail(loader: () async => const []),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('随机推荐'), findsNothing);
    });
  });

  group('站点列表自动定位', () {
    const entries = <SiteGridEntry>[
      (
        id: 'b-drama',
        name: '内置短剧',
        zone: SiteGridZone.builtin,
        group: SiteGridGroup.shortDrama,
      ),
      (
        id: 'i-video',
        name: '导入影视站',
        zone: SiteGridZone.import,
        group: SiteGridGroup.video,
      ),
    ];

    testWidgets('只给 selectedId 时也切到该站所在区并定位', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SiteGridDialog(
              sites: entries,
              selectedId: 'i-video',
              initialZone: SiteGridZone.builtin,
            ),
          ),
        ),
      );
      await tester.pump();
      // 选中站在导入区：打开时应该已经在导入区，而不是停在内置区。
      expect(
        find.byKey(const ValueKey('site-grid-row-i-video')),
        findsOneWidget,
      );
      // 滚动定位的那一次 ensureVisible 不能把弹窗搞崩（pump 两帧后仍在）。
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey('site-grid-row-i-video')),
        findsOneWidget,
      );
    });

    testWidgets('显式 focusSiteId 优先于 selectedId', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SiteGridDialog(
              sites: entries,
              selectedId: 'b-drama',
              focusSiteId: 'i-video',
              initialZone: SiteGridZone.builtin,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('site-grid-row-i-video')),
        findsOneWidget,
      );
    });
  });
}
