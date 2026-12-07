import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/media_item.dart';
import '../services/app_skin.dart';
import '../services/local_media_proxy.dart';
import '../services/poster_cache.dart';
import '../services/shell_proxy_url.dart';
import '../widgets/home/home_media_card.dart' show homeKindIcon, homeKindLabel;

/// 新骨架共用的零件。
///
/// 这一层的存在意义：骨架之间可以共用「胶囊标签 / 海报卡 / 大横幅 / 分类
/// 胶囊 / 浮动胶囊」这些块，但**不共用页面结构**——结构由各自骨架类决定。

/// 深色档调色板（首页 / 分类页在非墨水屏时都压在深紫蓝渐变底上）。
AppSkinPalette skeletonPalette() =>
    AppSkinPalette(skinNotifier.value, dark: true);

/// 卡片左下角的分类胶囊（录屏里那种半透明小黑条 + 白字）。
class SkeletonTagPill extends StatelessWidget {
  const SkeletonTagPill(this.text, {super.key, this.dense = false});

  final String text;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 5 : 6,
        vertical: dense ? 1.5 : 2.5,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: dense ? 9 : 10,
          height: 1.15,
          color: Colors.white.withValues(alpha: 0.92),
        ),
      ),
    );
  }
}

/// 一条条目要显示的角标文字：优先上游分类，其次种类。
String skeletonItemTag(MediaItem item) {
  for (final category in item.categories) {
    if (category.trim().isNotEmpty) return category.trim();
  }
  if (item.badge.trim().isNotEmpty) return item.badge.trim();
  return homeKindLabel(item.kind);
}

/// 条目副标题（标题下面那行小字）：完集进度 / 作者 / 评分，有哪个用哪个。
String skeletonItemSubtitle(MediaItem item) {
  if (item.ep.trim().isNotEmpty) return item.ep.trim();
  if (item.author.trim().isNotEmpty) return item.author.trim();
  if (item.score != null) return '评分 ${item.score!.toStringAsFixed(1)}';
  return '';
}

/// 统一封面：与自带结构同一条取图链路（本地代理 / 加密图 / 图床头）。
class SkeletonCover extends StatelessWidget {
  const SkeletonCover({
    super.key,
    required this.item,
    this.fit = BoxFit.cover,
    this.cacheWidth = 420,
  });

  final MediaItem item;
  final BoxFit fit;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            skeletonPalette().surfaceHigh,
            skeletonPalette().surfaceLowest,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          homeKindIcon(item.kind),
          color: Colors.white.withValues(alpha: 0.34),
          size: 34,
        ),
      ),
    );
    if (item.cover.trim().isEmpty) return fallback;
    final resolved = resolveCoverUrl(
      item.cover,
      proxyBase: LocalMediaProxy.instance.baseUrl,
      extraHeaders: item.coverHeaders,
    );
    return CachedNetworkImage(
      cacheManager: PosterCache.instance,
      imageUrl: resolved.url,
      httpHeaders: resolved.headers,
      fit: fit,
      memCacheWidth: cacheWidth,
      fadeInDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
    );
  }
}

/// 三列海报墙里的一张卡：海报 + 左下分类胶囊 + 卡下标题（录屏同款）。
class SkeletonPosterCard extends StatelessWidget {
  const SkeletonPosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.showSubtitle = false,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final bool showSubtitle;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    final subtitle = skeletonItemSubtitle(item);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SkeletonCover(item: item),
                  // 底部渐变压一层，胶囊与图上的白字才读得清。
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
                    left: 5,
                    right: 5,
                    bottom: 5,
                    child: SkeletonTagPill(skeletonItemTag(item), dense: true),
                  ),
                  if (item.ep.trim().isNotEmpty)
                    Positioned(
                      right: 5,
                      top: 5,
                      child: SkeletonTagPill(item.ep, dense: true),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: palette.ink,
            ),
          ),
          if (showSubtitle && subtitle.isNotEmpty) ...[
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

/// 三列海报墙：按宽度自适应列数（手机 3 列，平板 / 桌面最多 6 列）。
class SkeletonPosterWall extends StatelessWidget {
  const SkeletonPosterWall({
    super.key,
    required this.items,
    required this.onOpen,
    this.header,
    this.footer,
  });

  final List<MediaItem> items;
  final ValueChanged<MediaItem> onOpen;
  final Widget? header;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 900
            ? 6
            : width >= 620
            ? 5
            : width >= 480
            ? 4
            : 3;
        const gap = 10.0;
        final cardWidth = (width - gap * (columns - 1)) / columns;
        // 海报 3:4 + 标题行；标题字号固定，行高按 12.5 x 1.25 + 6 留够。
        final cardHeight = cardWidth * 4 / 3 + 28;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (header != null) header!,
            GridView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 14,
                crossAxisSpacing: gap,
                mainAxisExtent: cardHeight,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return SkeletonPosterCard(
                  item: item,
                  onTap: () => onOpen(item),
                );
              },
            ),
            if (footer != null) footer!,
          ],
        );
      },
    );
  }
}

/// 顶栏的分类文字条（录屏顶部那一排：标签 + 选中下划线 + 右侧 ≡）。
class SkeletonTopTabs extends StatelessWidget {
  const SkeletonTopTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onSelect,
    this.onOpenMore,
    this.leading,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback? onOpenMore;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          if (leading != null) leading!,
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: labels.length,
              separatorBuilder: (_, _) => const SizedBox(width: 18),
              itemBuilder: (context, i) {
                final active = i == index;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        labels[i],
                        style: TextStyle(
                          fontSize: active ? 16 : 14.5,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: active
                              ? palette.ink
                              : palette.ink.withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        height: 2.5,
                        width: active ? 20 : 0,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (onOpenMore != null)
            IconButton(
              onPressed: onOpenMore,
              icon: Icon(LucideIcons.menu, color: palette.ink, size: 20),
              tooltip: '更多',
            ),
        ],
      ),
    );
  }
}

/// 图标动作行：收藏 / 分类 / 搜索 / 最新 / 切换（录屏首页的那一排）。
class SkeletonActionBar extends StatelessWidget {
  const SkeletonActionBar({super.key, required this.actions});

  final List<SkeletonAction> actions;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        children: [
          for (final action in actions)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: action.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(action.icon, size: 21, color: palette.ink),
                      const SizedBox(height: 3),
                      Text(
                        action.label,
                        style: TextStyle(fontSize: 10.5, color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class SkeletonAction {
  const SkeletonAction(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// 站点条：一行小胶囊，左边是「站点」图标 + 当前这一区的站名，右边
/// 「切换」+ 箭头；整条可点，点了弹站点列表。
///
/// 2026-12-07 用户令：上一版换骨架后首页彻底没有切源入口（原来的「切换」
/// 键被拿去轮骨架了），点哪儿都弹不出站点列表。四套骨架统一挂这一条，
/// 保证任何结构下都能切源；不自带结构的页面仍走各自原有的头像入口。
class SkeletonZoneBar extends StatelessWidget {
  const SkeletonZoneBar({
    super.key,
    required this.onTap,
    this.siteLabel = '',
  });

  final VoidCallback onTap;
  final String siteLabel;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    final name = siteLabel.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('skeleton-zone-bar'),
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
            decoration: BoxDecoration(
              color: palette.surfaceHigh.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: palette.ink.withValues(alpha: 0.10),
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.globe, size: 15, color: palette.accent),
                const SizedBox(width: 6),
                Text(
                  '站点',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.muted,
                  ),
                ),
                if (name.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      name,
                      key: const ValueKey('skeleton-zone-bar-name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  '切换',
                  style: TextStyle(fontSize: 12, color: palette.accent),
                ),
                Icon(
                  LucideIcons.chevron_right,
                  size: 15,
                  color: palette.accent,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 整幅大横幅轮播：卡片宽度 ≈ 屏宽 84%，圆角 12，底部渐变压标题 + 分类胶囊，
/// 底下是圆点指示器（录屏里的那一块）。
class SkeletonBanner extends StatefulWidget {
  const SkeletonBanner({
    super.key,
    required this.items,
    required this.onOpen,
    this.autoPlay = true,
  });

  final List<MediaItem> items;
  final ValueChanged<MediaItem> onOpen;
  final bool autoPlay;

  @override
  State<SkeletonBanner> createState() => _SkeletonBannerState();
}

class _SkeletonBannerState extends State<SkeletonBanner>
    with SingleTickerProviderStateMixin {
  late final PageController _controller = PageController(
    viewportFraction: 0.84,
  );
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final palette = skeletonPalette();
    final height = (MediaQuery.sizeOf(context).width * 0.52).clamp(170.0, 320.0);
    return Column(
      children: [
        SizedBox(
          height: height,
          child: PageView.builder(
            controller: _controller,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) {
              final item = widget.items[i];
              return GestureDetector(
                onTap: () => widget.onOpen(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SkeletonCover(item: item, cacheWidth: 720),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.center,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xCC000000)],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 12,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SkeletonTagPill(skeletonItemTag(item)),
                              const SizedBox(height: 6),
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  height: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < widget.items.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                width: i == _index ? 14 : 5,
                height: 5,
                decoration: BoxDecoration(
                  color: i == _index
                      ? palette.accent
                      : palette.ink.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 分类胶囊条：横排可滑，选中项带色点（录屏里「动漫」前面那个绿点）。
class SkeletonChipBar extends StatelessWidget {
  const SkeletonChipBar({
    super.key,
    required this.labels,
    required this.index,
    required this.onSelect,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final active = i == index;
          return Center(
            child: GestureDetector(
              onTap: () => onSelect(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: active
                      ? palette.accent.withValues(alpha: 0.16)
                      : palette.ink.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: active
                        ? palette.accent.withValues(alpha: 0.65)
                        : Colors.transparent,
                    width: 0.9,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active) ...[
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: palette.secondary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                        color: active ? palette.ink : palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 区块标题（🔥 全站热播 那种）。
class SkeletonSectionTitle extends StatelessWidget {
  const SkeletonSectionTitle(
    this.text, {
    super.key,
    this.icon,
    this.trailing,
    this.onTapTrailing,
  });

  final String text;
  final IconData? icon;
  final String? trailing;
  final VoidCallback? onTapTrailing;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: palette.accent),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: palette.ink,
              ),
            ),
          ),
          if (trailing != null)
            GestureDetector(
              onTap: onTapTrailing,
              child: Row(
                children: [
                  Text(
                    trailing!,
                    style: TextStyle(fontSize: 12, color: palette.muted),
                  ),
                  Icon(
                    LucideIcons.chevron_right,
                    size: 15,
                    color: palette.muted,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 右下角浮动胶囊（录屏里「足迹 👣 换色」那颗）。
class SkeletonFloatPill extends StatelessWidget {
  const SkeletonFloatPill({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.bottom = 16,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return Positioned(
      right: 14,
      bottom: bottom,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: palette.secondary.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: palette.secondary.withValues(alpha: 0.5),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: palette.ink),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 骨架共用的状态页（加载 / 空 / 错误），与自带结构同一套文案口径。
class SkeletonStateView extends StatelessWidget {
  const SkeletonStateView({
    super.key,
    required this.icon,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = skeletonPalette();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 34, color: palette.muted),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: palette.muted),
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
