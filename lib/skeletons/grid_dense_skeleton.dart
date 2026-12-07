import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skin.dart';
import '../services/app_skeleton.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// 密排宫格骨架（2026-12-07 新建）。
///
/// 这一套的取向与其它几套正相反：**不放大卡片，而是把一屏塞满**。
///
/// ```
/// 顶栏（左侧「密排」+ 条目数，右侧搜索 / 分类两枚圆形图标）
/// 焦点横条（前 8 项，3:4 竖幅，图上压 NO.01 角标）
/// 分类胶囊条
/// 站点条（当前源 + 切换）
/// 分区标题「全部内容 · N 部」+ 右侧「更多」
/// 5 列密集海报网格（卡只有图和一行标题，扫一眼能对比几十部）
/// ```
///
/// 与「大图流」（三列海报墙）/「Koreplay 大卡片」（双列）/
/// 「杂志墙」（双列错落）/「竖列清单」（一行一条）的区别就在这个密度：
/// 小屏一屏能看到 25–30 部，适合「先扫一批再挑」的用法。
class GridDenseHomeSkeleton extends HomeSkeleton {
  const GridDenseHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.gridDense;

  /// 密集网格的目标卡宽（px）：按这个宽算列数，手机约 5 列、平板 7–8 列。
  static const double _targetCardWidth = 66;

  @override
  Widget build(BuildContext context, HomeSkeletonData data) {
    final palette = skeletonPalette();
    final items = data.items;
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
        child: ListView(
          key: const Key('skeleton_grid_dense_scroll'),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            _topBar(data, palette),
            if (items.length > 1) _spotlight(items, data, palette),
            if (data.categories.isNotEmpty)
              SkeletonChipBar(
                labels: data.categories,
                index: data.categoryIndex,
                onSelect: data.onSelectCategory,
              ),
            SkeletonZoneBar(
              onTap: data.onOpenSourcePicker,
              siteLabel: data.sourceLabel,
            ),
            SkeletonSectionTitle(
              data.categoryLabel.isEmpty
                  ? '全部内容'
                  : '${data.categoryLabel} · ${items.length} 部',
              icon: LucideIcons.layout_grid,
              trailing: '更多',
              onTapTrailing: data.onOpenCategoryPage,
            ),
            if (data.loading && items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 64),
                child: Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
              )
            else if (data.error != null && items.isEmpty)
              SkeletonStateView(
                icon: LucideIcons.cloud_off,
                title: data.error!,
                actionLabel: '重试',
                onAction: () => data.onRefresh(),
              )
            else if (items.isEmpty)
              const SkeletonStateView(
                icon: LucideIcons.inbox,
                title: '这个分类暂时没有内容',
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                child: _denseGrid(items, data, palette),
              ),
            if (data.loadingMore)
              Padding(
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
              )
            else if (!data.hasMore && items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Center(
                  child: Text(
                    '—— 没有更多了 ——',
                    style: TextStyle(fontSize: 11.5, color: palette.muted),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(HomeSkeletonData data, AppSkinPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '密排',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '共 ${data.items.length} 部 · 扫一眼挑一部',
                  style: TextStyle(fontSize: 11, color: palette.muted),
                ),
              ],
            ),
          ),
          _roundIcon(
            key: const Key('skeleton_grid_dense_search'),
            icon: LucideIcons.search,
            palette: palette,
            onTap: data.onOpenSearch,
          ),
          const SizedBox(width: 8),
          _roundIcon(
            key: const Key('skeleton_grid_dense_category'),
            icon: LucideIcons.layout_grid,
            palette: palette,
            onTap: data.onOpenCategoryPage,
          ),
        ],
      ),
    );
  }

  Widget _roundIcon({
    required Key key,
    required IconData icon,
    required AppSkinPalette palette,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: palette.surfaceHigh,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 17, color: palette.ink),
      ),
    );
  }

  /// 焦点横条：前 8 项竖幅大卡，图上压 NO.01 序号角标。
  Widget _spotlight(
    List<MediaItem> items,
    HomeSkeletonData data,
    AppSkinPalette palette,
  ) {
    final picks = items.take(8).toList(growable: false);
    return SizedBox(
      height: 186,
      child: ListView.separated(
        key: const Key('skeleton_grid_dense_spotlight'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
        itemCount: picks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final item = picks[index];
          return GestureDetector(
            key: ValueKey('skeleton-grid-dense-spotlight-${item.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => data.onOpenItem(item),
            child: SizedBox(
              width: 118,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          SkeletonCover(item: item, cacheWidth: 300),
                          Positioned(
                            left: 5,
                            top: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                'NO.${(index + 1).toString().padLeft(2, '0')}',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  color: palette.accent,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 密集网格：按目标卡宽算列数（3–8 列），卡只有封面 + 一行标题。
  Widget _denseGrid(
    List<MediaItem> items,
    HomeSkeletonData data,
    AppSkinPalette palette,
  ) {
    const gap = 6.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns =
            (constraints.maxWidth / (_targetCardWidth + gap)).floor().clamp(
              3,
              8,
            );
        final cardWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        final titleHeight = 15.0;
        return GridView.builder(
          key: const Key('skeleton_grid_dense_grid'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: 9,
            mainAxisExtent: cardWidth * 1.42 + titleHeight,
          ),
          itemCount: items.length,
          itemBuilder: (_, index) {
            final item = items[index];
            return GestureDetector(
              key: ValueKey('skeleton-grid-dense-card-${item.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => data.onOpenItem(item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          SkeletonCover(item: item, cacheWidth: 220),
                          if (item.ep.trim().isNotEmpty)
                            Positioned(
                              left: 3,
                              bottom: 3,
                              right: 3,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  item.ep.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.15,
                      color: palette.ink,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
