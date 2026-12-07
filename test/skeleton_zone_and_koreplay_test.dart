import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/app_skin.dart';
import 'package:fqapp/services/app_skeleton.dart';
import 'package:fqapp/skeletons/home_skeleton.dart';
import 'package:fqapp/skeletons/skeleton_registry.dart';

/// 2026-12-07：骨架页换源入口回归。
///
/// 事故现场：上一版换成非自带骨架后，首页那一排图标里的「切换」被拿去
/// 轮骨架，骨架页上再没有任何打开站点列表的入口——用户点哪儿都弹不出
/// 站点列表，也切不了源。
///
/// 这里钉三件事：
/// 1. 四套骨架都渲染出「站点」入口，点下去真的回调到 onOpenSourcePicker；
/// 2. 站点名会显示在条上（没名字时也不留空壳）；
/// 3. 骨架注册表补了 Koreplay 那套，枚举往返正常。
void main() {
  HomeSkeletonData data({
    required VoidCallback onOpenSourcePicker,
    String sourceLabel = '番茄影视',
  }) => HomeSkeletonData(
    items: const <MediaItem>[],
    categories: const ['推荐', '影视'],
    categoryIndex: 1,
    loading: false,
    loadingMore: false,
    hasMore: false,
    error: null,
    onRefresh: () async {},
    onLoadMore: () {},
    onSelectCategory: (_) {},
    onOpenItem: (_) {},
    onOpenSearch: () {},
    onOpenCategoryPage: () {},
    onOpenRanks: () {},
    onOpenSourcePicker: onOpenSourcePicker,
    sourceLabel: sourceLabel,
  );

  for (final skeleton in AppSkeleton.values) {
    final impl = homeSkeletonFor(skeleton);
    if (impl == null) continue;
    testWidgets('${appSkeletonLabel(skeleton)}：站点入口能点开', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) =>
                  impl.build(ctx, data(onOpenSourcePicker: () => opened++)),
            ),
          ),
        ),
      );
      await tester.pump();

      final bar = find.byKey(const ValueKey('skeleton-zone-bar'));
      final action = find.text('站点');
      // 大图流走动作行、其余三套走站点条——两条路都认。
      final target = bar.evaluate().isNotEmpty ? bar : action;
      expect(target, findsWidgets, reason: '${appSkeletonLabel(skeleton)} 没有站点入口');

      await tester.tap(target.first);
      await tester.pump();
      expect(opened, 1, reason: '${appSkeletonLabel(skeleton)} 点了站点没回调');
    });
  }

  testWidgets('站点条显示当前源名，名字为空时不显示空壳', (tester) async {
    final impl = homeSkeletonFor(AppSkeleton.railRows)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => impl.build(
              ctx,
              data(onOpenSourcePicker: () {}, sourceLabel: '鉴黄师'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('鉴黄师'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => impl.build(
              ctx,
              data(onOpenSourcePicker: () {}, sourceLabel: ''),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('skeleton-zone-bar-name')), findsNothing);
  });

  test('Koreplay 骨架已登记，名字往返一致', () {
    expect(appSkeletonFromName('koreplay'), AppSkeleton.koreplay);
    expect(appSkeletonName(AppSkeleton.koreplay), 'koreplay');
    expect(appSkeletonLabel(AppSkeleton.koreplay), 'Koreplay 大卡片');
    expect(homeSkeletonFor(AppSkeleton.koreplay), isNotNull);
    // 自带结构不在注册表里：查不到就走原路，一个像素都不动。
    expect(homeSkeletonFor(AppSkeleton.classic), isNull);
  });

  group('Koreplay 皮肤', () {
    test('三套皮肤各是各的：主色 / 画布 / 圆角都不撞', () {
      final xianxia = AppSkinPalette(AppSkin.xianxia, dark: false);
      final neon = AppSkinPalette(AppSkin.neon, dark: false);
      final koreplay = AppSkinPalette(AppSkin.koreplay, dark: false);
      expect(koreplay.accent, const Color(0xFF2F6BFF));
      expect(koreplay.accent, isNot(neon.accent));
      expect(koreplay.accent, isNot(xianxia.accent));
      expect(koreplay.canvas, const Color(0xFFF2F3F7));
      expect(
        AppSkinTokens(AppSkin.koreplay).cardRadius,
        isNot(AppSkinTokens(AppSkin.neon).cardRadius),
      );
    });

    test('仙侠历史取值一个都没变（老用户升级后不变样）', () {
      final dark = AppSkinPalette(AppSkin.xianxia, dark: true);
      final light = AppSkinPalette(AppSkin.xianxia, dark: false);
      expect(light.accent, const Color(0xFF9C7C1C));
      expect(dark.accent, const Color(0xFFD4AF37));
      expect(AppSkinTokens(AppSkin.xianxia).cardRadius, 16);
      expect(AppSkinTokens(AppSkin.xianxia).appBarCentered, isTrue);
      expect(AppSkinTokens(AppSkin.xianxia).navFloating, isTrue);
    });

    test('偏好名往返：koreplay 不会被读成仙侠', () {
      expect(appSkinFromName('koreplay'), AppSkin.koreplay);
      expect(appSkinName(AppSkin.koreplay), 'koreplay');
      expect(appSkinFromName('乱写的值'), AppSkin.xianxia);
    });
  });
}
