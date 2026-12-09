/// 详情页「本片剧照」来源裁决（2026-12-09 用户报障定版）。
///
/// 报障形态：成人站详情简介下「本片剧照 全部 20」横滚里混入
/// 别的作品封面。定根：部分站点蜘蛛（如内置 Jable）把详情页
/// 整页 HTML 里的截图缩略图正则全刮进 `stills`（上限正好
/// 20），推荐/相关作品的封面同在 `videos_screenshots` 路径
/// 下，一并被刮进来；壳侧旧逻辑又把本站 + 番号补全 + 搜索
/// 回填三路剧照合并展示，污染列表排在最前，JavDB 真剧照
/// 反而被挤到后面甚至截断。
///
/// 定版原则：剧照区只放本片真实剧照，拿不到就隐藏整区，
/// 绝不拿别的作品封面凑数。来源优先级（成人/番号作品）：
/// 站点自身真实剧照 → JavDB → 1wk → ltxlib → JavBus（均按番号）。
/// 站点剧照一旦检出混入他作封面，整表不可信、整表丢弃，
/// 直接落到下一路，不逐张挑拣（挑剩下的也无法证明是本片）。
library;

/// 图片地址归一（比对用）：剥 `@Referer=...` 老式头后缀、
/// 去 query/fragment、host 小写。路径大小写保留（图床路径
/// 区分大小写时不误判同图）。
String normalizeStillUrl(String url) {
  var text = url.trim();
  final at = text.indexOf('@');
  // 只剥路径之后的 @头后缀，避免误伤 userinfo 形态。
  final schemeEnd = text.indexOf('://');
  if (at > 0 && (schemeEnd < 0 || at > schemeEnd + 3)) {
    final slash = text.indexOf('/', schemeEnd < 0 ? 0 : schemeEnd + 3);
    if (slash >= 0 && at > slash) text = text.substring(0, at);
  }
  final hash = text.indexOf('#');
  if (hash >= 0) text = text.substring(0, hash);
  final query = text.indexOf('?');
  if (query >= 0) text = text.substring(0, query);
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return text;
  return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}${uri.path}';
}

/// 清洗一路剧照：去空、去重（归一比对、保留原地址）、
/// 剔除与本片封面同一张的图（封面不冒充剧照）。
List<String> cleanStills(List<String> stills, {String cover = ''}) {
  final coverKey = cover.trim().isEmpty ? '' : normalizeStillUrl(cover);
  final seen = <String>{};
  final result = <String>[];
  for (final url in stills) {
    final text = url.trim();
    if (text.isEmpty) continue;
    final key = normalizeStillUrl(text);
    if (key == coverKey) continue;
    if (seen.add(key)) result.add(text);
  }
  return result;
}

/// 站点剧照是否被他作封面污染：任一张与推荐/相关/作品区
/// 他作封面同图即整表污染（整页刮图型蜘蛛的典型形态）。
bool siteStillsPolluted(
  List<String> siteStills, {
  required Iterable<String> otherCovers,
}) {
  final others = <String>{
    for (final cover in otherCovers)
      if (cover.trim().isNotEmpty) normalizeStillUrl(cover),
  };
  if (others.isEmpty) return false;
  for (final url in siteStills) {
    if (url.trim().isEmpty) continue;
    if (others.contains(normalizeStillUrl(url))) return true;
  }
  return false;
}

/// 截图路径视频 id 过滤（整页刮图型蜘蛛的第二道闸）：
/// `videos_screenshots/<视频id>/...` 形态的图按视频 id 分组
/// ——本片真剧照同属一个 id，推荐他作封面各属别的 id。
/// 封面带 id 时只留与封面同 id 的；封面无 id 时只留最大组
/// （并列最大且不止一组 = 分不清本片，整表丢弃落下一路）。
/// 非此形态的图原样保留（不误伤正常站剧照）。
List<String> filterScreenshotIds(List<String> stills, {String cover = ''}) {
  final idPattern = RegExp(r'videos_screenshots/(\d+)/');
  String? idOf(String url) => idPattern.firstMatch(url)?.group(1);
  final groups = <String, int>{};
  for (final url in stills) {
    final id = idOf(url);
    if (id != null) groups[id] = (groups[id] ?? 0) + 1;
  }
  if (groups.length <= 1) return stills;
  final coverId = idOf(cover);
  String? keepId = coverId;
  if (keepId == null || !groups.containsKey(keepId)) {
    final sorted = groups.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (sorted.length > 1 && sorted[0].value == sorted[1].value) {
      // 分不清哪组是本片：带 id 的图全丢，只留非此形态的。
      return [
        for (final url in stills)
          if (idOf(url) == null) url,
      ];
    }
    keepId = sorted.first.key;
  }
  return [
    for (final url in stills)
      if (idOf(url) == null || idOf(url) == keepId) url,
  ];
}

/// 剧照来源裁决：按优先级取第一路非空的干净剧照。
///
/// - [siteStills] 站点自带：先查污染，污染整表丢弃；
/// - [javdbStills] JavDB 按番号（番号精确命中才有，见补全链）；
/// - [onewkStills] 1wk 按番号；
/// - [ltxlibStills] ltxlib 按番号（备用兜底）；
/// - [javbusStills] JavBus 按番号（备用兜底）；
/// - [javlibraryStills] JavLibrary 样本图兜底；
/// - [searchFillStills] 同站同名条目回填（非 JAV 路，排最后）。
///
/// 每一路都剔封面同图、去重、上限 [cap]。全空回空表，
/// 页面据此隐藏剧照区，不凑数。
List<String> resolveDetailStills({
  List<String> siteStills = const [],
  List<String> javdbStills = const [],
  List<String> onewkStills = const [],
  List<String> ltxlibStills = const [],
  List<String> javbusStills = const [],
  List<String> javlibraryStills = const [],
  List<String> searchFillStills = const [],
  String cover = '',
  Iterable<String> otherCovers = const [],
  int cap = 24,
}) {
  final candidates = <List<String>>[
    if (!siteStillsPolluted(siteStills, otherCovers: otherCovers))
      filterScreenshotIds(siteStills, cover: cover),
    javdbStills,
    onewkStills,
    ltxlibStills,
    javbusStills,
    javlibraryStills,
    if (!siteStillsPolluted(searchFillStills, otherCovers: otherCovers))
      filterScreenshotIds(searchFillStills, cover: cover),
  ];
  for (final source in candidates) {
    final cleaned = cleanStills(source, cover: cover);
    if (cleaned.isNotEmpty) return cleaned.take(cap).toList();
  }
  return const [];
}
