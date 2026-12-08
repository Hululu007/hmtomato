import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/media_item.dart' show Chapter;
import '../home/home_design.dart';
import '../player/story_player_panel.dart' show episodeTileLabel;
import 'series_detail_theme.dart';

/// 选集剧照瓦片的图源解析：三档兜底，与 tvbox-silicon 的
/// `TMDBEpisodeTile` 同一口径（`.audit/tvbox-silicon` 源码实读）：
///
/// 1. 集自带图（海阔条目 `pic`、TVBox 目录 `pic`）：最准，就是这一集的画面；
/// 2. 刮削到的该集剧照（TMDB 季/集 `still_path`，按集号对齐）；
/// 3. 本片剧照池 / 封面按集号轮流：源和刮削都不给图时，至少让选集有画面，
///    而不是一排灰格；同一部剧只有一张封面时，这就是「封面 + 集号角标」。
///
/// 三档都拿不到就返回空串，调用方退回只画集名的旧版式——绝不拿空地址去
/// 请求，也不拿同一张占位图铺满整屏假装有图。
class EpisodeStillResolver {
  EpisodeStillResolver({
    required this.episodes,
    this.seriesStills = const <String>[],
    this.seriesCover = '',
    this.tmdbStills = const <int, String>{},
    this.frameFiles = const <int, String>{},
    this.captureEnabled = false,
    this.absoluteUrl,
  });

  final List<Chapter> episodes;

  /// 本片剧照（详情页「本片剧照」那一排，`FilmSiteDetail.stills`）。
  final List<String> seriesStills;

  /// 本片封面：剧照池为空时的最后一档。
  final String seriesCover;

  /// 集下标 → 该集剧照（**绝对**地址）。刮削回来之前是空表。
  final Map<int, String> tmdbStills;

  /// 集下标 → 本地截帧文件路径（见 `EpisodeFrameCapture`）：站不给每集图、
  /// 也刮不到剧照时，用这一集自己的画面当瓦片图。截好一帧就多一条。
  final Map<int, String> frameFiles;

  /// 这台设备能不能截帧（原生通道自报）。能就是「图源还可以再来」，即使
  /// 现在一张图都没有，也先把剧照版式撑起来，等截帧陆续落位。
  final bool captureEnabled;

  /// 相对地址转绝对（详情页传 `ApiClient.absoluteUrl`）。
  final String Function(String raw)? absoluteUrl;

  String _abs(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return '';
    final convert = absoluteUrl;
    return convert == null ? text : convert(text);
  }

  /// 轮流图池：剧照在前、封面兜底，去重后保持顺序。
  List<String> get pool {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in [...seriesStills, seriesCover]) {
      final url = _abs(raw);
      if (url.isEmpty || !seen.add(url)) continue;
      result.add(url);
    }
    return result;
  }

  /// 轮转用的图池：只取本片剧照，**不含封面**，且至少 2 张才轮。
  ///
  /// 2026-12-08 修：原来把封面也算进池子轮流铺，结果「本片剧照」为空
  /// 的剧（绝大多数）每一集都是同一张海报——用户截图《妈》就是这情况，
  /// 一排 8 格全是那张群像海报，看着等于没有图。封面绝不参与轮转；
  /// 剧照池本身不足 2 张时也不轮，宁可退回集名小格。
  List<String> get _rotationPool {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in seriesStills) {
      final url = _abs(raw);
      if (url.isEmpty || !seen.add(url)) continue;
      result.add(url);
    }
    return result.length >= 2 ? result : const <String>[];
  }

  /// 这一集该显示什么图；空串 = 没有图，画集号格。
  String urlFor(int index) {
    if (index < 0 || index >= episodes.length) return '';
    final own = _abs(episodes[index].pic);
    if (own.isNotEmpty) return own;
    // 本集真实截帧排在刮削之前：截出来的一定是这一集的画面，比按集号
    // 猜出来的剧照准（错季、错集名都不会串到别的集去）。
    final frame = frameFiles[index];
    if (frame != null && frame.isNotEmpty) return frame;
    final scraped = tmdbStills[index];
    if (scraped != null && scraped.isNotEmpty) return scraped;
    final images = _rotationPool;
    if (images.isEmpty) return '';
    return images[index % images.length];
  }

  /// 有效不同的图有几张（集自带图 / 刮削图 / 剧照轮转，去重计数）。
  int get distinctImageCount {
    final set = <String>{};
    for (var index = 0; index < episodes.length; index++) {
      final url = urlFor(index);
      if (url.isNotEmpty) set.add(url);
    }
    return set.length;
  }

  /// 至少 2 张不同的图才值得切剧照版式。
  ///
  /// 只有 1 张（典型是「只有封面」）时整排图长得一模一样，信息量为零，
  /// 还不如集名小格带集号清楚——退回旧版式是这里唯一正确的选择。
  bool get hasAnyImage => distinctImageCount >= 2 || captureEnabled;
}

/// 选集剧照瓦片：16:9 图 + 集名（+ 状态行），当前集描边环。
///
/// 版式对齐 tvbox-silicon：图占满瓦片宽，集名压在下面一行，集号做成图上
/// 角的小胶囊（源给了图时不再用大字压图，免得挡脸）。
class EpisodeStillTile extends StatelessWidget {
  const EpisodeStillTile({
    super.key,
    required this.index,
    required this.episode,
    required this.imageUrl,
    required this.current,
    required this.watched,
    required this.onTap,
  });

  final int index;
  final Chapter episode;
  final String imageUrl;
  final bool current;
  final bool watched;
  final VoidCallback? onTap;

  String get _badge => episodeTileLabel(
    index: index,
    trailer: episode.trailer,
    highlight: episode.highlight,
    title: episode.title,
  );

  /// 副行：已看 / 新 / 不可播——与集名同高，保证同行瓦片齐平。
  String get _status {
    if (episode.disabled) return '不可播';
    if (current) return '当前';
    if (watched) return '已看';
    if (episode.newlyUpdate) return '新';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final accent = seriesAccent(palette);
    final radius = BorderRadius.circular(10);
    final status = _status;
    final nameColor = episode.disabled
        ? palette.muted.withValues(alpha: 0.55)
        : current
        ? seriesAccentText(palette)
        : palette.ink;
    return Semantics(
      button: true,
      selected: current,
      enabled: !episode.disabled,
      label: '第 ${index + 1} 集 ${episode.title}',
      excludeSemantics: true,
      onTap: onTap,
      child: Opacity(
        opacity: episode.disabled ? 0.55 : 1,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: radius,
                      child: _picture(palette, accent),
                    ),
                    Positioned(
                      left: 5,
                      top: 5,
                      child: _badgeChip(palette),
                    ),
                    if (current)
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              border: Border.all(color: accent, width: 2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Text(
                episode.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.25,
                  fontWeight: current ? FontWeight.w600 : FontWeight.w400,
                  color: nameColor,
                ),
              ),
              SizedBox(
                height: 14,
                child: status.isEmpty
                    ? null
                    : Text(
                        status,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: current
                              ? seriesAccentText(palette)
                              : palette.muted,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badgeChip(HomePalette palette) {
    final text = _badge;
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10,
          height: 1.3,
          fontWeight: FontWeight.w600,
          color: Colors.white,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _picture(HomePalette palette, Color accent) {
    if (imageUrl.isEmpty) {
      return ColoredBox(
        color: palette.soft,
        child: Center(
          child: Text(
            _badge,
            maxLines: 1,
            style: TextStyle(
              fontSize: 26,
              fontStyle: FontStyle.italic,
              fontWeight: FontWeight.w800,
              color: palette.muted.withValues(alpha: 0.6),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    }
    if (!imageUrl.startsWith('http')) {
      // 本地截帧文件：不走网络缓存，直接读文件；读不出来照样退集号格。
      return Image.file(
        File(imageUrl),
        fit: BoxFit.cover,
        cacheWidth: 360,
        errorBuilder: (_, _, _) => ColoredBox(
          color: palette.soft,
          child: Center(
            child: Text(
              _badge,
              maxLines: 1,
              style: TextStyle(
                fontSize: 26,
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w800,
                color: palette.muted.withValues(alpha: 0.6),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      memCacheWidth: 360,
      placeholder: (_, _) => ColoredBox(color: palette.soft),
      errorWidget: (_, _, _) => ColoredBox(
        color: palette.soft,
        child: Icon(Icons.broken_image_outlined, size: 18, color: palette.muted),
      ),
    );
  }
}

/// 选集剧照网格：自适应列（目标卡宽 150），行高按图高 + 两行字算死，
/// 免得同一段里高低不齐。
class EpisodeStillGrid extends StatelessWidget {
  const EpisodeStillGrid({
    super.key,
    required this.order,
    required this.resolver,
    required this.currentIndex,
    required this.watched,
    required this.onSelect,
  });

  /// 要显示的集下标（已按倒序 / 分段排好）。
  final List<int> order;
  final EpisodeStillResolver resolver;
  final int currentIndex;
  final Set<int> watched;
  final ValueChanged<int> onSelect;

  static const double _spacing = 10;
  static const double _targetTile = 150;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = ((width + _spacing) / (_targetTile + _spacing))
            .floor()
            .clamp(2, 4);
        final tileWidth = (width - _spacing * (columns - 1)) / columns;
        final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
        // 16:9 图 + 5 间距 + 集名 15 + 状态 14。
        final extent = tileWidth * 9 / 16 + 5 + 15 * scale + 14 * scale;
        return GridView.builder(
          key: const ValueKey('series-episode-still-grid'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: _spacing,
            mainAxisExtent: extent,
          ),
          itemCount: order.length,
          itemBuilder: (context, position) {
            final index = order[position];
            final episode = resolver.episodes[index];
            return EpisodeStillTile(
              // 与集名小格同一个 key：选集区的「点第 N 格」在两种版式下
              // 是同一件事，测试与自动化入口不必按版式分叉。
              key: ValueKey('series-episode-$index'),
              index: index,
              episode: episode,
              imageUrl: resolver.urlFor(index),
              current: index == currentIndex,
              watched: watched.contains(index),
              onTap: episode.disabled ? null : () => onSelect(index),
            );
          },
        );
      },
    );
  }
}
