import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skin.dart';
import '../services/app_skeleton.dart';
import 'home_skeleton.dart';
import 'skeleton_parts.dart';

/// Koreplay 骨架（2026-12-07 新建，按 Koreplay 1.6.0 的界面结构提取）。
///
/// 提取来源：官方仓库只放官网与安装包（应用源码私有、界面插件是加密
/// payload），所以这一套是按其公开截图与设置项还原出来的**结构**，不是
/// 抄代码：
///
/// ```
/// 大字标题（当前分类）+ 右侧两枚圆形图标（搜索 / 分类）
/// 分类胶囊条
/// 站点条（当前源 + 切换）
/// 分区标题「最近添加」+ 右侧「更多」
/// 双列大卡：圆角 20、无描边、3:4 海报压标签、标题两行、灰副标题
/// ```
///
/// 与其它几套的区别：**卡片大、留白多、标题字号大**，一屏信息量最少，
/// 靠圆角和间距撑质感；分两列而不是三列，标题能读全。
class KoreplayHomeSkeleton extends HomeSkeleton {
  const KoreplayHomeSkeleton();

  @override
  AppSkeleton get id => AppSkeleton.koreplay;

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
          key: const Key('skeleton_koreplay_scroll'),
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            _header(data, palette),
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
              data.categoryLabel.isEmpty ? '最近添加' : '${data.categoryLabel}精选',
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
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: _bigGrid(items, data, palette),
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

  Widget _header(HomeSkeletonData data, AppSkinPalette palette) {
    final title = data.categoryLabel.isEmpty ? '发现' : data.categoryLabel;
    final count = data.items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 27,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  count == 0 ? '正在载入' : '共 $count 部 · 为你挑选',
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
            icon: Icon(LucideIcons.layout_grid, size: 20, color: palette.ink),
            tooltip: '分类',
          ),
        ],
      ),
    );
  }

  /// 双列大卡：圆角 20、无描边，海报 3:4，标题最多两行。
  Widget _bigGrid(
    List<MediaItem> items,
    HomeSkeletonData data,
    AppSkinPalette palette,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 780 ? 3 : 2;
        const gap = 12.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;
        // 海报 3:4 + 两行标题（12.5 * 1.3 * 2）+ 副标题 + 间距。
        final cardHeight = cardWidth * 4 / 3 + 52;
        return GridView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 16,
            crossAxisSpacing: gap,
            mainAxisExtent: cardHeight,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return _KoreplayCard(
              key: ValueKey('koreplay-card-${item.id}'),
              item: item,
              onTap: () => data.onOpenItem(item),
              palette: palette,
            );
          },
        );
      },
    );
  }
}

class _KoreplayCard extends StatelessWidget {
  const _KoreplayCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.palette,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final AppSkinPalette palette;

  @override
  Widget build(BuildContext context) {
    final subtitle = skeletonItemSubtitle(item);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SkeletonCover(item: item),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.center,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0x88000000)],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: SkeletonTagPill(skeletonItemTag(item)),
                  ),
                  if (item.ep.trim().isNotEmpty)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: SkeletonTagPill(item.ep, dense: true),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.ink,
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: palette.muted),
            ),
          ],
        ],
      ),
    );
  }
}
