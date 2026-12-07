import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skeleton.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// 杂志墙骨架：
///
/// ```
/// 大字分类名 + 期号装饰 + 搜索 / 分类图标
/// 分类胶囊条
/// 头条大卡（全宽 16:9，标题 + 摘要压在底部渐变上）
/// 双列错落墙（左列 3:4、右列 4:5，带 01/02 序号角标）
/// ```
///
/// 与三列海报墙的区别是「排版有主次」：一屏里有一张头条、一列长图、
/// 一列方图，眼睛有落点；适合内容量不大、想慢慢翻的分类。
class MagazineHomeSkeleton extends HomeSkeleton {
  const MagazineHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.magazine;

  @override
  Widget build(BuildContext context, HomeSkeletonData data) {
    final palette = skeletonPalette();
    final items = data.items;
    final lead = items.isEmpty ? null : items.first;
    final rest = items.isEmpty ? <MediaItem>[] : items.skip(1).toList();
    final left = <MediaItem>[];
    final right = <MediaItem>[];
    for (var i = 0; i < rest.length; i++) {
      (i.isEven ? left : right).add(rest[i]);
    }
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
          key: const Key('skeleton_magazine_scroll'),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data.categoryLabel.isEmpty ? '本期精选' : data.categoryLabel,
                          style: TextStyle(
                            fontSize: 26,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: palette.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '共 ${items.length} 部 · 编辑推荐',
                          style: TextStyle(fontSize: 11.5, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: data.onOpenSearch,
                    icon: Icon(LucideIcons.search, size: 20, color: palette.ink),
                    tooltip: '搜索',
                  ),
                  IconButton(
                    onPressed: data.onOpenCategoryPage,
                    icon: Icon(
                      LucideIcons.layout_grid,
                      size: 20,
                      color: palette.ink,
                    ),
                    tooltip: '分类',
                  ),
                ],
              ),
            ),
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
            if (data.loading && items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 60),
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
            else ...[
              if (lead != null) _LeadCard(item: lead, onTap: () => data.onOpenItem(lead)),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 18, 14, 10),
                child: Row(
                  children: [
                    Container(
                      width: 3,
                      height: 14,
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      '继续翻',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          for (var i = 0; i < left.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _MagazineCard(
                                item: left[i],
                                index: i * 2 + 2,
                                aspect: 3 / 4,
                                onTap: () => data.onOpenItem(left[i]),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        children: [
                          for (var i = 0; i < right.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _MagazineCard(
                                item: right[i],
                                index: i * 2 + 3,
                                aspect: 4 / 5,
                                onTap: () => data.onOpenItem(right[i]),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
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
          ],
        ),
      ),
    );
  }
}

class _LeadCard extends StatelessWidget {
  const _LeadCard({required this.item, required this.onTap});

  final MediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                SkeletonCover(item: item, cacheWidth: 900),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x22000000), Color(0xE6000000)],
                    ),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SkeletonTagPill('头条 · ${skeletonItemTag(item)}'),
                      const SizedBox(height: 6),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 19,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      if (skeletonItemSubtitle(item).isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          skeletonItemSubtitle(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MagazineCard extends StatelessWidget {
  const _MagazineCard({
    required this.item,
    required this.index,
    required this.aspect,
    required this.onTap,
  });

  final MediaItem item;
  final int index;
  final double aspect;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: aspect,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SkeletonCover(item: item, cacheWidth: 520),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.center,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0x99000000)],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 7,
                    top: 7,
                    child: Text(
                      index.toString().padLeft(2, '0'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        fontStyle: FontStyle.italic,
                        color: Colors.white.withValues(alpha: 0.86),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    right: 6,
                    child: SkeletonTagPill(
                      skeletonItemTag(item),
                      dense: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.28,
              fontWeight: FontWeight.w500,
              color: palette.ink,
            ),
          ),
        ],
      ),
    );
  }
}
