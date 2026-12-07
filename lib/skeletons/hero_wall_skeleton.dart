import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../pages/library_page.dart';
import '../services/app_skeleton.dart';
import '../widgets/series_detail/moyi_detail_theme.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// 大图流骨架（录屏那套结构）：
///
/// ```
/// 分类文字条（选中带下划线 + 右侧 ≡）
/// 图标动作行（收藏 / 分类 / 搜索 / 最新 / 切换）
/// 整幅大横幅轮播（84% 屏宽、圆角 12、底部渐变标题 + 分类胶囊 + 圆点）
/// 🔥 区块标题
/// 三列海报墙（海报 + 左下分类胶囊 + 卡下标题）
/// ```
///
/// 与自带结构的区别是**结构本身**：自带结构是「品牌行 + 分类条 + 卡片网格 +
/// 浮动胶囊底栏」，这里是「大图先行 + 文字条 + 海报墙」，两者页面骨架不同，
/// 不是同一套结构换个配色。
class HeroWallHomeSkeleton extends HomeSkeleton {
  const HeroWallHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.heroWall;

  @override
  Widget build(BuildContext context, HomeSkeletonData data) {
    final bannerItems = [
      for (final item in data.items)
        if (item.cover.trim().isNotEmpty) item,
    ].take(8).toList();
    final wallItems = data.items;
    return RefreshIndicator(
      onRefresh: data.onRefresh,
      backgroundColor: skeletonPalette().surface,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis != Axis.vertical) return false;
          if (notification.metrics.pixels >=
              notification.metrics.maxScrollExtent - 480) {
            if (data.hasMore && !data.loadingMore) data.onLoadMore();
          }
          return false;
        },
        child: CustomScrollView(
          key: const Key('skeleton_hero_wall_scroll'),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (data.categories.isNotEmpty)
                    SkeletonTopTabs(
                      labels: data.categories,
                      index: data.categoryIndex,
                      onSelect: data.onSelectCategory,
                      onOpenMore: data.onOpenCategoryPage,
                    ),
                  SkeletonActionBar(
                    actions: [
                      SkeletonAction(
                        LucideIcons.heart,
                        '收藏',
                        () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => const LibraryPage(),
                          ),
                        ),
                      ),
                      SkeletonAction(
                        LucideIcons.layout_grid,
                        '分类',
                        data.onOpenCategoryPage,
                      ),
                      SkeletonAction(LucideIcons.search, '搜索', data.onOpenSearch),
                      SkeletonAction(
                        LucideIcons.flame,
                        '最新',
                        () => data.onRefresh(),
                      ),
                      SkeletonAction(
                        LucideIcons.globe,
                        '站点',
                        data.onOpenSourcePicker,
                      ),
                      SkeletonAction(
                        LucideIcons.refresh_cw,
                        '换肤',
                        _cycleSkeleton,
                      ),
                    ],
                  ),
                  if (bannerItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: SkeletonBanner(
                        items: bannerItems,
                        onOpen: data.onOpenItem,
                      ),
                    ),
                  SkeletonSectionTitle(
                    data.categoryLabel.isEmpty
                        ? '全站热播'
                        : '${data.categoryLabel}热播',
                    icon: LucideIcons.flame,
                    trailing: '更多',
                    onTapTrailing: data.onOpenCategoryPage,
                  ),
                ],
              ),
            ),
            if (data.loading && wallItems.isEmpty)
              const SliverToBoxAdapter(child: _SkeletonLoading())
            else if (data.error != null && wallItems.isEmpty)
              SliverToBoxAdapter(
                child: SkeletonStateView(
                  icon: LucideIcons.cloud_off,
                  title: data.error!,
                  actionLabel: '重试',
                  onAction: () => data.onRefresh(),
                ),
              )
            else if (wallItems.isEmpty)
              const SliverToBoxAdapter(
                child: SkeletonStateView(
                  icon: LucideIcons.inbox,
                  title: '这个分类暂时没有内容',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                sliver: SliverToBoxAdapter(
                  child: SkeletonPosterWall(
                    items: wallItems,
                    onOpen: data.onOpenItem,
                  ),
                ),
              ),
            if (data.loadingMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: skeletonPalette().accent,
                      ),
                    ),
                  ),
                ),
              ),
            if (!data.hasMore && wallItems.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Center(
                    child: Text(
                      '—— 没有更多了 ——',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: skeletonPalette().muted,
                      ),
                    ),
                  ),
                ),
              ),
            // 底栏是浮动胶囊，正文底部留出它的高度，最后一行不被压住。
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      ),
    );
  }

  /// 「切换」按钮：按枚举顺序把所有骨架轮一遍（自带 → 大图流 → 泳道流 →
  /// 杂志墙 → 竖列清单 → 自带）。新增骨架只改枚举，这里不用动。
  static void _cycleSkeleton() {
    final order = AppSkeleton.values;
    final current = order.indexOf(skeletonNotifier.value);
    skeletonNotifier.value = order[(current + 1) % order.length];
  }
}

class _SkeletonLoading extends StatelessWidget {
  const _SkeletonLoading();

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 10,
        runSpacing: 14,
        children: [
          for (var i = 0; i < 6; i++)
            SizedBox(
              width: (MediaQuery.sizeOf(context).width - 44) / 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: 3 / 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.surfaceHigh.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 10,
                    width: 60,
                    decoration: BoxDecoration(
                      color: palette.surfaceHigh.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 骨架宿主：页面侧只调这一个入口，把「背景 / 深色主题 / 安全区」统一包好，
/// 各骨架只管画内容。
Widget buildSkeletonPage(
  BuildContext context,
  HomeSkeleton skeleton,
  HomeSkeletonData data,
) {
  return Scaffold(
    backgroundColor: Colors.transparent,
    body: MoyiPageBackground(
      child: Theme(
        data: Theme.of(context).copyWith(brightness: Brightness.dark),
        child: SafeArea(
          bottom: false,
          child: MediaQuery.sizeOf(context).width >= 840
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 840),
                    child: skeleton.build(context, data),
                  ),
                )
              : skeleton.build(context, data),
        ),
      ),
    ),
  );
}

/// 列表用到的条目类型（供骨架内部做类型断言时的统一出口）。
typedef SkeletonItem = MediaItem;
