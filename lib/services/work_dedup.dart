/// 无码去重合并（Momomo79 新学批4，只取行为逻辑自写）。
///
/// 同一片在不同站/库里番号写法不一：连字符版（123456-789）、
/// 下划线版（123456_789）、无分隔版（123456789）是同一部。
/// 归一键相同只是候选，还须四重校验（厂牌/时长±3min/女优/标题）
/// 全过才判同片，防番号撞车误合并；合并保留资料更完整的一条
/// （五项加权评分），其余条的缺字段并入保留条。
///
/// 服务层入口：演员库作品列表、收藏列表在展示/入库前调
/// [dedupeWorks] 即可；本文件不绑具体库表结构，用 [WorkRecord]
/// 做适配层，调用方把自家模型映射进来、再按保留条 id 回查原模型。
library;

/// 一条可去重的作品记录（适配层）。
class WorkRecord {
  const WorkRecord({
    required this.id,
    required this.code,
    this.title = '',
    this.coverUrl = '',
    this.studio = '',
    this.durationMinutes,
    this.actresses = const [],
    this.tags = const [],
    this.releaseDate = '',
    this.synopsis = '',
  });

  /// 调用方自家主键（合并后按它回查原模型）。
  final String id;

  /// 番号原文（任意分隔写法）。
  final String code;
  final String title;
  final String coverUrl;

  /// 厂牌/发行商。
  final String studio;

  /// 时长（分钟）；未知为 null。
  final int? durationMinutes;
  final List<String> actresses;
  final List<String> tags;

  /// 发行日期原文（yyyy-MM-dd 等），只判有无与等值。
  final String releaseDate;
  final String synopsis;

  WorkRecord copyWith({
    String? title,
    String? coverUrl,
    String? studio,
    int? durationMinutes,
    List<String>? actresses,
    List<String>? tags,
    String? releaseDate,
    String? synopsis,
  }) => WorkRecord(
    id: id,
    code: code,
    title: title ?? this.title,
    coverUrl: coverUrl ?? this.coverUrl,
    studio: studio ?? this.studio,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    actresses: actresses ?? this.actresses,
    tags: tags ?? this.tags,
    releaseDate: releaseDate ?? this.releaseDate,
    synopsis: synopsis ?? this.synopsis,
  );
}

/// 番号归一：大写、去连字符/下划线/空格/点。
/// `123456-789`、`123456_789`、`123456789` → `123456789`；
/// 有码 `ABC-123`、`abc_123` → `ABC123` 同样归一。
String normalizeWorkCode(String code) =>
    code.toUpperCase().replaceAll(RegExp(r'[-_\s.]'), '');

/// 从标题里提取番号（收藏/演员库列表常只有标题带番号）：
/// 无码日期型 `123456-789`/`123456_789` 优先，其次有码 `ABC-123`。
/// 提不到回空串，该条不参与去重（原样保留）。
String extractWorkCode(String title) {
  final uncensored = RegExp(r'\d{6}[-_]\d{2,}').firstMatch(title);
  if (uncensored != null) return uncensored.group(0)!;
  final coded = RegExp(r'[A-Za-z]{2,}[-_]\d{2,}').firstMatch(title);
  return coded?.group(0) ?? '';
}

String _normText(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s\-_·・:：/／]'), '');

/// 标题相似度：归一后字符二元组 Jaccard（0..1）。
/// 任一为空返回 null（无从校验，不判死也不判过）。
double? titleSimilarity(String a, String b) {
  final na = _normText(a);
  final nb = _normText(b);
  if (na.isEmpty || nb.isEmpty) return null;
  if (na == nb) return 1;
  Set<String> bigrams(String s) => {
    for (var i = 0; i + 1 < s.length; i++) s.substring(i, i + 2),
  };
  final ba = bigrams(na);
  final bb = bigrams(nb);
  if (ba.isEmpty || bb.isEmpty) return na == nb ? 1 : 0;
  final inter = ba.intersection(bb).length;
  final union = ba.union(bb).length;
  return union == 0 ? 0 : inter / union;
}

/// 四重校验结果（逐项可查，界面/日志能说清为什么没合并）。
class DedupCheck {
  const DedupCheck({
    required this.sameCode,
    required this.studioOk,
    required this.durationOk,
    required this.actressOk,
    required this.titleOk,
  });

  final bool sameCode;
  final bool studioOk;
  final bool durationOk;
  final bool actressOk;
  final bool titleOk;

  bool get isSameWork =>
      sameCode && studioOk && durationOk && actressOk && titleOk;
}

/// 四重校验：归一番号相同为前提，再逐项核。
/// 某项资料缺失（任一为空）时该项不判死（缺资料≠不同片），
/// 但四项全缺时只剩番号相同——无码番号足够唯一，仍判同片；
/// 有资料冲突（厂牌不同/时长差>3min/女优无交集/标题太不像）
/// 任一成立即判不同片。
DedupCheck checkSameWork(WorkRecord a, WorkRecord b) {
  final sameCode =
      normalizeWorkCode(a.code).isNotEmpty &&
      normalizeWorkCode(a.code) == normalizeWorkCode(b.code);

  final studioOk =
      a.studio.trim().isEmpty ||
      b.studio.trim().isEmpty ||
      _normText(a.studio) == _normText(b.studio);

  final da = a.durationMinutes;
  final db = b.durationMinutes;
  final durationOk = da == null || db == null || (da - db).abs() <= 3;

  final actressOk =
      a.actresses.isEmpty ||
      b.actresses.isEmpty ||
      a.actresses
          .map(_normText)
          .toSet()
          .intersection(b.actresses.map(_normText).toSet())
          .isNotEmpty;

  final sim = titleSimilarity(a.title, b.title);
  // 标题含番号/站名噪音时相似度天然偏低，阈值取 0.35；
  // 完全不同片的标题二元组交集通常接近 0。
  final titleOk = sim == null || sim >= 0.35;

  return DedupCheck(
    sameCode: sameCode,
    studioOk: studioOk,
    durationOk: durationOk,
    actressOk: actressOk,
    titleOk: titleOk,
  );
}

/// 资料完整度五项加权（满分 100）：封面 25 / 女优 20 / 时长 15 /
/// 标签 15 / 发行日期+简介 25（日期 10 + 简介 15，简介按长度折算）。
double completenessScore(WorkRecord w) {
  var score = 0.0;
  if (w.coverUrl.trim().isNotEmpty) score += 25;
  if (w.actresses.isNotEmpty) score += 20;
  if (w.durationMinutes != null && w.durationMinutes! > 0) score += 15;
  if (w.tags.isNotEmpty) score += 15;
  if (w.releaseDate.trim().isNotEmpty) score += 10;
  final synLen = w.synopsis.trim().length;
  if (synLen > 0) score += synLen >= 60 ? 15 : 15 * synLen / 60;
  return score;
}

/// 把 [other] 的资料补进 [keeper] 的空缺处（女优/标签取并集），
/// 已有字段不覆盖——保留条是资料更完整的那条，它的值优先。
WorkRecord mergeInto(WorkRecord keeper, WorkRecord other) {
  List<String> union(List<String> x, List<String> y) {
    final seen = x.map(_normText).toSet();
    return [
      ...x,
      for (final v in y)
        if (!seen.contains(_normText(v))) v,
    ];
  }

  return keeper.copyWith(
    title: keeper.title.isNotEmpty ? keeper.title : other.title,
    coverUrl: keeper.coverUrl.isNotEmpty ? keeper.coverUrl : other.coverUrl,
    studio: keeper.studio.isNotEmpty ? keeper.studio : other.studio,
    durationMinutes: keeper.durationMinutes ?? other.durationMinutes,
    actresses: union(keeper.actresses, other.actresses),
    tags: union(keeper.tags, other.tags),
    releaseDate: keeper.releaseDate.isNotEmpty
        ? keeper.releaseDate
        : other.releaseDate,
    synopsis: keeper.synopsis.length >= other.synopsis.length
        ? keeper.synopsis
        : other.synopsis,
  );
}

/// 去重合并结果：保留条 + 被并掉的条 id（调用方据此删/藏原记录）。
class DedupResult {
  const DedupResult({required this.kept, required this.mergedIds});

  /// 合并后的保留条（已补齐缺字段），顺序按首次出现。
  final List<WorkRecord> kept;

  /// 被合并掉的记录 id。
  final List<String> mergedIds;
}

/// 列表去重：按归一番号分组，组内与当前保留条四重校验全过才并；
/// 校验不过的（番号撞车的不同片）各自保留，不误杀。
/// 保留条取完整度最高者（同分取先出现者）。
DedupResult dedupeWorks(List<WorkRecord> works) {
  final kept = <WorkRecord>[];
  final mergedIds = <String>[];
  // 归一番号 → kept 中同组下标（可能多条：撞车的不同片）。
  final groups = <String, List<int>>{};

  for (final work in works) {
    final key = normalizeWorkCode(work.code);
    if (key.isEmpty) {
      kept.add(work);
      continue;
    }
    final indices = groups.putIfAbsent(key, () => []);
    var merged = false;
    for (final i in indices) {
      if (!checkSameWork(kept[i], work).isSameWork) continue;
      // 同片：完整度高者当保留条，低者资料补进去。
      if (completenessScore(work) > completenessScore(kept[i])) {
        mergedIds.add(kept[i].id);
        kept[i] = mergeInto(work, kept[i]);
      } else {
        mergedIds.add(work.id);
        kept[i] = mergeInto(kept[i], work);
      }
      merged = true;
      break;
    }
    if (!merged) {
      indices.add(kept.length);
      kept.add(work);
    }
  }
  return DedupResult(kept: kept, mergedIds: mergedIds);
}
