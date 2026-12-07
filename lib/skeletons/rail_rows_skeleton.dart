import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skeleton.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// 泳道流骨架（Netflix 式）：
///
/// ```
/// 分类文字条
/// 整幅大横幅轮播
/// 每条泳道：标题 + 右侧「更多」+ 横滑海报（卡宽 118，3:4，左下分类胶囊）
/// ```
///
/// 泳道按条目自带的第一个分类标签自动分组（数据里没有标签就归到「全部」
/// 一条），所以同一条数据在不同分类下会长出不同的泳道，不需要额外接口。
class RailRowsHomeSkeleton extends HomeSkeleton {
  const RailRowsHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.railRows;

  /// 把条目按第一个分类标签分组，组内按原顺序；组名去重保序。
  List<({String title, List<MediaItem> items})> _rails(
    List<MediaItem> items,
  ) {
    final buckets = <String, List<MediaItem>>{};
    for (final item in items) {
      final tag = skeletonItemTag(item);
      buckets.putIfAbsent(tag, () => []).add(item);
    }
    final rails = [
      for (final entry in buckets.entries)
        if (entry.value.length >= 3) (title: entry.key, items: entry.value),
    ];
    // 分组太碎（全是小桶）时退回一条「全部」，免得满屏只有一个半条泳道。
    if (rails.length < 2) {
      return [(title: '全部', items: items)];
    }
    return rails;
  }

  @override
  Widget build(BuildContext context, HomeSkeletonData data) {
    final palette = skeletonPalette();
    final bannerItems = [
      for (final item in data.items)
        if (item.cover.trim().isNotEmpty) item,
    ].take(8).toList();
    final rails = _rails(data.items);
    return RefreshIndicator(
      onRefresh: data.onRefresh,
      backgroundColor: palette.surface,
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
          key: const Key('skeleton_rail_rows_scroll'),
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
                  SkeletonZoneBar(
                    onTap: data.onOpenSourcePicker,
                    siteLabel: data.sourceLabel,
                  ),
                  if (bannerItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 2),
                      child: SkeletonBanner(
                        items: bannerItems,
                        onOpen: data.onOpenItem,
                      ),
                    ),
                  if (data.loading && data.items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 56),
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.accent,
                        ),
                      ),
                    )
                  else if (data.error != null && data.items.isEmpty)
                    SkeletonStateView(
                      icon: LucideIcons.cloud_off,
                      title: data.error!,
                      actionLabel: '重试',
                      onAction: () => data.onRefresh(),
                    )
                  else if (data.items.isEmpty)
                    const SkeletonStateView(
                      icon: LucideIcons.inbox,
                      title: '这个分类暂时没有内容',
                    ),
                ],
              ),
            ),
            for (final rail in rails)
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonSectionTitle(
                      rail.title,
                      icon: LucideIcons.layers,
                      trailing: '全部',
                      onTapTrailing: () => data.onSelectCategory(
                        data.categoryIndex,
                      ),
                    ),
                    SizedBox(
                      height: 196,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: rail.items.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, i) {
                          final item = rail.items[i];
                          return SizedBox(
                            width: 118,
                            child: SkeletonPosterCard(
                              item: item,
                              onTap: () => data.onOpenItem(item),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            if (data.loadingMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.accent,
                      ),
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      ),
    );
  }
}
