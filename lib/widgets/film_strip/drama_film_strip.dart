import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/media_item.dart';
import '../../services/api_client.dart';
import '../../services/drama_site_content.dart';
import '../../services/drama_site_play.dart';
import '../../services/episode_source_cache.dart';
import 'film_strip_preview.dart';
import 'hourly_rotation.dart';

/// 短剧区胶卷带卡挑选（纯函数）：只留有封面的视频卡，按 id
/// 去重保序（列表顺序即热门/最新排名），截前 [limit] 张。
List<MediaItem> pickDramaFilmStripItems(
  List<MediaItem> items, {
  int limit = 24,
}) {
  final seen = <String>{};
  final picked = <MediaItem>[];
  for (final item in items) {
    if (item.cover.trim().isEmpty) continue;
    if (!seen.add(item.id)) continue;
    picked.add(item);
    if (picked.length >= limit) break;
  }
  return picked;
}

/// 短剧卡预览取流：与内联播放同一条链——目录第一集 →
/// content(stream) → [EpisodeSource]。外站卡（`engine:` 来源）
/// 走站源预览取流。任一环失败回 null，胶卷带保持海报跳过
/// （[FilmStripPreview] 口径：失败不卡、不报错）。
Future<FilmStripSource?> resolveDramaPreviewSource(MediaItem item) async {
  if (item.source.startsWith('engine:')) {
    final source = await resolveSitePreviewSource(
      item.source.substring('engine:'.length),
      DramaSiteItem(
        id: item.seriesId ?? item.id,
        title: item.title,
        cover: item.cover,
        remark: item.ep,
      ),
    );
    return source == null
        ? null
        : FilmStripSource(source.url, keyHex: source.keyHex);
  }
  final tab = item.kind == 'manju' ? '漫剧' : '短剧';
  String? episodeId = item.episodeId;
  if (episodeId == null || episodeId.isEmpty) {
    // 内层超时与影视区胶卷同口径放宽：旧 3 秒冷启目录常超时，
    // 整条带只剩海报（外层总预算 12 秒，目录+取流各 6 秒）。
    final volumes = await ApiClient.instance
        .directoryChapters(item.seriesId ?? item.id, tab: tab)
        .timeout(const Duration(seconds: 6));
    for (final volume in volumes) {
      if (volume.isNotEmpty) {
        episodeId = volume.first.itemId;
        break;
      }
    }
  }
  if (episodeId == null || episodeId.isEmpty) return null;
  final response = await ApiClient.instance
      .content(episodeId, tab: tab, mode: 'stream')
      .timeout(const Duration(seconds: 6));
  final source = EpisodeSource.fromResponse(response);
  if (source.url.isEmpty) return null;
  return FilmStripSource(source.url, keyHex: source.keyHex);
}

/// 短剧区频道条下方的影片胶卷带（2026-12-09 用户令「短剧区
/// 也加」+「都要自动播放预览」）：当前频道短剧卡（封面+标题+
/// TOP 角标），从右到左滚动、可见卡自动静音预览播放（并发
/// ≤3、失败留海报跳过，[FilmStripPreview] 口径），点卡进
/// 播放。每小时轮换一批（同小时稳定、跨小时换批）。
///
/// 固定区口径：本组件由页面放在滚动网格之外（频道条正下方），
/// 滑动网格时胶卷带与频道条/搜索行一起固定，只有网格滚动。
class DramaFilmStrip extends StatefulWidget {
  const DramaFilmStrip({
    super.key,
    required this.items,
    required this.salt,
    required this.onTap,
    this.resolvePreview,
    this.previewAllowed = true,
  });

  /// 排名池（当前频道条目，顺序即排名）。
  final List<MediaItem> items;

  /// 小时轮换盐（各频道各换各的批）。
  final String salt;

  final void Function(MediaItem item) onTap;

  /// 测试/成人档注入取流；为空走 [resolveDramaPreviewSource]。
  final Future<FilmStripSource?> Function(MediaItem item)? resolvePreview;

  /// 成人门禁等外部判据：false 时只滚海报不预览。
  final bool previewAllowed;

  @override
  State<DramaFilmStrip> createState() => _DramaFilmStripState();
}

/// 短剧胶卷取流缓存：只缓存成功源，失败不缓存——旧实现把
/// 失败 Future 一并缓存，瞬时超时后该卡整会话永不重试、
/// 永远海报（与 [FilmStripPreview] 失败滚出清标记下一圈
/// 再试的口径冲突）。在飞请求共享一程，不并发重复取流。
class DramaPreviewSourceCache {
  final _ok = <String, FilmStripSource>{};
  final _inflight = <String, Future<FilmStripSource?>>{};

  Future<FilmStripSource?> resolve(
    String id,
    Future<FilmStripSource?> Function() load,
  ) {
    final cached = _ok[id];
    if (cached != null) return Future.value(cached);
    return _inflight.putIfAbsent(id, () async {
      try {
        final source = await load();
        if (source != null) _ok[id] = source;
        return source;
      } catch (_) {
        return null;
      } finally {
        _inflight.remove(id);
      }
    });
  }
}

class _DramaFilmStripState extends State<DramaFilmStrip> {
  List<(MediaItem, int)> _shown = const [];
  int? _bucket;
  Timer? _hourTimer;

  /// 取流结果缓存（只存成功），marquee 接力不重复打目录/取流。
  final _sourceCache = DramaPreviewSourceCache();

  @override
  void initState() {
    super.initState();
    _resample();
    _hourTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || widget.items.isEmpty) return;
      if (_bucket != hourlyBucket(DateTime.now())) {
        setState(_resample);
      }
    });
  }

  @override
  void dispose() {
    _hourTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(DramaFilmStrip old) {
    super.didUpdateWidget(old);
    if (old.salt != widget.salt ||
        old.items.length != widget.items.length ||
        old.items.firstOrNull?.id != widget.items.firstOrNull?.id) {
      _resample();
    }
  }

  void _resample() {
    _bucket = hourlyBucket(DateTime.now());
    final pool = pickDramaFilmStripItems(widget.items);
    final ranked = [for (var i = 0; i < pool.length; i++) (pool[i], i + 1)];
    _shown = hourlySample(ranked, 8, salt: 'drama-strip:${widget.salt}');
  }

  Future<FilmStripSource?> _resolve(MediaItem item) {
    return _sourceCache.resolve(
      item.id,
      () => (widget.resolvePreview ?? resolveDramaPreviewSource)(item),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_shown.isEmpty) return const SizedBox.shrink();
    final byId = {for (final (item, _) in _shown) item.id: item};
    return FilmStripPreview(
      items: [
        for (final (item, rank) in _shown)
          FilmStripItem(
            id: item.id,
            title: item.title,
            cover: item.cover,
            badge:
                'TOP$rank'
                '${item.ep.isEmpty ? '' : ' · ${item.ep}'}',
            coverHeaders: item.coverHeaders,
          ),
      ],
      previewAllowed: widget.previewAllowed,
      resolve: (stripItem) async {
        final item = byId[stripItem.id];
        if (item == null) return null;
        return _resolve(item);
      },
      onTap: (stripItem) {
        final item = byId[stripItem.id];
        if (item != null) widget.onTap(item);
      },
    );
  }
}
