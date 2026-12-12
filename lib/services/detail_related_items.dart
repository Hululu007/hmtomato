/// 详情页关联推荐（2026-12-12 用户令，12.90）：推荐不取
/// 站点目录/文件夹凑数，改走关联数据——本地导入库同女优/
/// 同类作品优先，在线 JavDB 相关推荐（relative_movies）与
/// 演员其他作品（actor_movies）补位。关联不到就少推/不显，
/// 不拿文件夹、分类卡凑。
///
/// 条目 id 统一打 `actress:<番号>` 前缀：点开走演员库作品
/// 详情页按番号入口（页内本地库反查 + 在线搜线 + 自动播），
/// 不回当前站点客户端（网盘/影视站 detail 认不出库内番号）。
library;

import '../actress/actress_javdb_api.dart';
import '../actress/actress_library_db.dart';
import 'drama_site_content.dart';

/// 关联推荐条目 id 前缀（点开路由判定用）。
const detailRelatedActressPrefix = 'actress:';

String _normCode(String code) =>
    code.trim().toUpperCase().replaceAll(RegExp(r'[\s_]+'), '-');

DramaSiteItem _relatedItem({
  required String code,
  required String title,
  required String cover,
  required String remark,
  required String category,
}) {
  return DramaSiteItem(
    id: '$detailRelatedActressPrefix${code.trim()}',
    title: title.trim().isEmpty ? code.trim() : title.trim(),
    cover: cover.trim(),
    remark: remark.trim(),
    category: category,
  );
}

/// 本地库作品行（detail.related / works items 同形）→ 关联
/// 推荐条目：只收带番号+标题的真作品，排除本片、按番号
/// 去重。纯函数，可单测。
List<DramaSiteItem> relatedItemsFromDbRows(
  Iterable<dynamic> rows, {
  required String selfCode,
  Set<String>? seen,
}) {
  final self = _normCode(selfCode);
  final keys = seen ?? <String>{};
  final out = <DramaSiteItem>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final code = (row['vodId'] ?? row['code'] ?? '').toString().trim();
    final title = (row['title'] ?? '').toString().trim();
    if (code.isEmpty || title.isEmpty) continue;
    final key = _normCode(code);
    if (key == self || !keys.add(key)) continue;
    final actress = (row['actress'] ?? '').toString().trim();
    final date = (row['date'] ?? '').toString().trim();
    out.add(
      _relatedItem(
        code: code.toUpperCase(),
        title: title,
        cover: (row['pic'] ?? '').toString(),
        remark: actress.isNotEmpty ? actress : date,
        category: '本地库',
      ),
    );
  }
  return out;
}

/// JavDB 关联作品（relative/actor movies）→ 关联推荐条目：
/// 只收带番号的真作品，排除本片、按番号去重。纯函数。
List<DramaSiteItem> relatedItemsFromJavdbMovies(
  Iterable<JavdbMovie> movies, {
  required String selfCode,
  Set<String>? seen,
}) {
  final self = _normCode(selfCode);
  final keys = seen ?? <String>{};
  final out = <DramaSiteItem>[];
  for (final movie in movies) {
    final code = movie.number.trim();
    if (code.isEmpty) continue;
    final key = _normCode(code);
    if (key == self || !keys.add(key)) continue;
    out.add(
      _relatedItem(
        code: code,
        title: movie.title,
        cover: movie.poster,
        remark: movie.releaseDate,
        category: 'JavDB',
      ),
    );
  }
  return out;
}

/// 关联推荐取数：本地库优先（同番号 detail 的 related 已是
/// 同女优→同类口径；不够再按女优名取 works），在线 JavDB
/// 相关/演员作品补位。任一路失败吞错留空，永不抛错——
/// 推荐取不到整区不显，不挡详情与播放。
///
/// [dbHandle]/[javdbClient] 是测试注入缝；生产缺省走共享
/// 本地库与 JavDB 真客户端。
Future<List<DramaSiteItem>> loadDetailRelatedItems({
  required String code,
  List<String> actressNames = const [],
  int limit = 12,
  Future<Map<String, dynamic>> Function(Map<String, dynamic> request)?
  dbHandle,
  JavdbApiClient? javdbClient,
}) async {
  final trimmed = code.trim();
  if (trimmed.isEmpty && actressNames.isEmpty) return const [];
  final handle = dbHandle ?? ActressLibraryDbFallback.shared.handle;
  final seen = <String>{};
  final out = <DramaSiteItem>[];

  void addAll(List<DramaSiteItem> items) {
    for (final item in items) {
      if (out.length >= limit) return;
      out.add(item);
    }
  }

  // 本地库一：同番号 detail 自带 related（同女优优先、同类
  // 兜底，库层已排好序）。
  if (trimmed.isNotEmpty) {
    try {
      final res = await handle({
        'op': 'detail',
        'vodId': trimmed.toLowerCase(),
      }).timeout(const Duration(seconds: 8));
      final item = res['item'];
      if (res['ok'] == true && item is Map) {
        final related = item['related'];
        if (related is List) {
          addAll(
            relatedItemsFromDbRows(related, selfCode: trimmed, seen: seen),
          );
        }
      }
    } catch (_) {
      // 本地库读不到走在线补位，不报错。
    }
  }

  // 本地库二：按女优名取作品（detail related 不够时补同
  // 女优真作品；只取第一位女优，防多女优串味）。
  final actress = actressNames
      .map((name) => name.trim())
      .firstWhere((name) => name.isNotEmpty, orElse: () => '');
  if (out.length < limit && actress.isNotEmpty) {
    try {
      final res = await handle({
        'op': 'works',
        'actress': actress,
        'page': 1,
        'limit': limit,
      }).timeout(const Duration(seconds: 8));
      final items = res['items'];
      if (res['ok'] == true && items is List) {
        addAll(relatedItemsFromDbRows(items, selfCode: trimmed, seen: seen));
      }
    } catch (_) {
      // 同上，吞错走在线。
    }
  }

  // 在线补位：JavDB 相关推荐 + 演员其他作品（番号关联的
  // 真作品，带封面）。本地已够数就不打在线。
  if (out.length < limit && trimmed.isNotEmpty) {
    try {
      final supplement = await actressJavdbSupplement(
        code: trimmed,
        client: javdbClient ?? JavdbApiClient(),
      );
      final extra = supplement?.extra;
      if (extra != null) {
        addAll(
          relatedItemsFromJavdbMovies(
            extra.relativeMovies,
            selfCode: trimmed,
            seen: seen,
          ),
        );
        addAll(
          relatedItemsFromJavdbMovies(
            extra.actorMovies,
            selfCode: trimmed,
            seen: seen,
          ),
        );
      }
    } catch (_) {
      // 在线取不到就少推，不凑数。
    }
  }
  return out;
}
