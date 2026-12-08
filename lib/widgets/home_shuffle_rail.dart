import 'dart:math';

import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../services/drama_site_content.dart';
import '../services/midnight_gate.dart';
import '../services/source_registry.dart';
import 'home/home_design.dart';
import 'home/home_shelf.dart' show HomeSectionHeader;
import 'series_detail/moyi_detail_theme.dart';

/// 首页「随机推荐」轨道：从成人站 + 随机影视站各抽几条影片混在一起。
///
/// 2026-12-08 用户令：首页推荐要把成人站与随机站的影片**混进来**（混淆，
/// 不按来源分段、不露站名），点卡片直接进壳里的站点详情 → 播放器，
/// **不跳转到该站点**（条目 source 打 `engine:<siteId>`，主页按此前缀
/// 走 `openDramaSiteItem`，全程在本 App 内）。
///
/// 取数口径：
/// - 候选 = 已启用且 `contentType` 在 {video, mixed} 的登记站 + 核心影视站；
/// - 成人站（🔞 前缀或 extra.isAdult）先随机挑 1 个，其余普通站再随机挑几个；
/// - 每站取「首个非 author 分类」的第一页（最多 20 条），拿不到就跳过；
/// - 汇总后整批打乱，取前 [limit] 条——顺序每次进页都不一样，这就是"混淆"。
class HomeShuffleFilmRail extends StatefulWidget {
  const HomeShuffleFilmRail({
    super.key,
    this.onOpen,
    this.loader,
    this.limit = 12,
  });

  final void Function(MediaItem item)? onOpen;

  /// 预览/测试注入假数据：不为空时不走网络。
  final Future<List<MediaItem>> Function()? loader;

  final int limit;

  @override
  State<HomeShuffleFilmRail> createState() => _HomeShuffleFilmRailState();
}

class _HomeShuffleFilmRailState extends State<HomeShuffleFilmRail> {
  var _loading = true;
  var _items = const <MediaItem>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = widget.loader != null
          ? await widget.loader!()
          : await loadShuffleFilmItems(limit: widget.limit);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 没有内容就整块不占位：没有成人站 / 没解锁的用户不该看到一条空标题。
    if (!_loading && _items.isEmpty) {
      // slivers 里只能放 sliver：空态用 SliverToBoxAdapter 包一层。
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final scaler = MediaQuery.textScalerOf(context);
    // 轨道高 = 封面高 + 间距 8 + 两行标题；卡片宽由封面高按 3:4 反推，
    // 这样文字放大时卡片跟着变宽，不会把标题挤出格。
    const coverHeight = 132.0;
    final textHeight = scaler.scale(13) * 1.35 * 2;
    final railHeight = coverHeight + 8 + textHeight;
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HomeSectionHeader(title: '随机推荐'),
          if (_loading)
            SizedBox(
              height: railHeight,
              child: const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            SizedBox(
              height: railHeight,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) =>
                    _tile(context, _items[index], railHeight),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, MediaItem item, double height) {
    final scaler = MediaQuery.textScalerOf(context);
    final textHeight = scaler.scale(13) * 1.35 * 2;
    final coverHeight = height - 8 - textHeight;
    final width = coverHeight * 3 / 4;
    return SizedBox(
      width: width,
      child: InkWell(
        key: ValueKey('home-shuffle-${item.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onOpen == null ? null : () => widget.onOpen!(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: item.cover.isEmpty
                    ? Container(color: moyiDarkCardFill)
                    : Image.network(
                        item.cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            Container(color: moyiDarkCardFill),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              // 标题原样显示：不拼站名、不加来源标签，混在推荐里不分家。
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 取「随机推荐」的影片：成人站 + 随机影视站，混排打散。
///
/// 站与条目都随机会让每次进首页不一样，靠的是 [random]（测试可注入固定种子）。
Future<List<MediaItem>> loadShuffleFilmItems({
  Random? random,
  int limit = 12,
  int extraStations = 3,
}) async {
  final rng = random ?? Random();
  await SourceRegistry.instance.load();
  final registry = SourceRegistry.instance;
  final candidates = [
    for (final entry in registry.custom)
      if (entry.enabled &&
          entry.extra['builtin'] != true &&
          (entry.contentType == ContentType.video ||
              entry.contentType == ContentType.mixed))
        entry,
  ];
  if (candidates.isEmpty) return const [];

  bool isAdult(SourceEntry entry) =>
      entry.extra['isAdult'] == true || MidnightGate.isAdultName(entry.name);

  final adult = candidates.where(isAdult).toList()..shuffle(rng);
  final normal = candidates.where((entry) => !isAdult(entry)).toList()
    ..shuffle(rng);

  final picked = <SourceEntry>[];
  // 成人站最多混 2 个（用户要的是"混进来"，不是整屏成人）。
  picked.addAll(adult.take(2));
  picked.addAll(normal.take(extraStations));
  if (picked.isEmpty) picked.addAll(candidates.take(extraStations));

  Future<List<MediaItem>> fetchOne(SourceEntry entry) async {
    try {
      final client = await registry.clientFor(entry.id);
      if (client == null) return const [];
      final categories = await client.categories();
      var tried = 0;
      for (final category in categories) {
        if (category.id == 'author') continue;
        if (tried >= 2) break;
        tried++;
        final page = await client.catalog(category.id, 1);
        if (page.items.isEmpty) continue;
        return [
          for (final item in page.items.take(8))
            if (item.id.isNotEmpty && item.title.isNotEmpty)
              _shuffleItem(item, entry),
        ];
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  final batches = await Future.wait(picked.map(fetchOne));
  final items = [for (final batch in batches) ...batch];
  if (items.isEmpty) return const [];
  items.shuffle(rng);
  // 同一部片可能被几个站都收录：按标题去重，只留先到的那条。
  final seen = <String>{};
  final out = <MediaItem>[];
  for (final item in items) {
    if (!seen.add(item.title.trim())) continue;
    out.add(item);
    if (out.length >= limit) break;
  }
  return out;
}

MediaItem _shuffleItem(DramaSiteItem item, SourceEntry entry) => MediaItem(
  id: item.id,
  title: item.title,
  cover: item.cover,
  author: '',
  badge: '',
  ep: item.remark,
  kind: 'video',
  seriesId: item.id,
  // 打 engine 前缀：主页据此走站内详情链路，全程不跳外部站点。
  source: 'engine:${entry.id}',
);
