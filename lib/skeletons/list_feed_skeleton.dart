import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skeleton.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// 竖列清单骨架：一行一条，左边大封面（约 92×122）、右边标题两行 + 分类
/// 胶囊 + 副标题，条与条之间一条细线。
///
/// 与「大图流」的差别不只在密度：大图流是「看封面挑片子」，这一套是
/// 「按标题找东西」——同一份数据，两种完全不同的扫读方式。
class ListFeedHomeSkeleton extends HomeSkeleton {
  const ListFeedHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.listFeed;

  @override
  Widget build(BuildContext context, HomeSkeletonData data) {
    final palette = skeletonPalette();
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
          key: const Key('skeleton_list_feed_scroll'),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.only(bottom: 96),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                children: [
                  Icon(LucideIcons.list, size: 16, color: palette.accent),
                  const SizedBox(width: 6),
                  Text(
                    data.categoryLabel.isEmpty
                        ? '全部内容'
                        : '${data.categoryLabel} · 共 ${data.items.length} 条',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                ],
              ),
            ),
            if (data.loading && data.items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 60),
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
              )
            else
              for (var i = 0; i < data.items.length; i++)
                _ListRow(
                  item: data.items[i],
                  onTap: () => data.onOpenItem(data.items[i]),
                  showDivider: i != data.items.length - 1,
                ),
            if (data.loadingMore)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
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
          ],
        ),
      ),
    );
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow({
    required this.item,
    required this.onTap,
    required this.showDivider,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 92,
                  height: 122,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: SkeletonCover(
                      item: item,
                      cacheWidth: 260,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: SizedBox(
                    height: 122,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                            color: palette.ink,
                          ),
                        ),
                        const SizedBox(height: 7),
                        SkeletonTagPill(skeletonItemTag(item)),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Text(
                            skeletonItemSubtitle(item),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: palette.muted,
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Icon(
                              LucideIcons.play,
                              size: 12,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '打开',
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.accent,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (showDivider)
            Padding(
              padding: const EdgeInsets.only(left: 115),
              child: Divider(
                height: 0.6,
                thickness: 0.6,
                color: palette.line.withValues(alpha: 0.45),
              ),
            ),
        ],
      ),
    );
  }
}
