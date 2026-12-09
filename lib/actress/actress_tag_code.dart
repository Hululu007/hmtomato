import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'actress_models.dart' show normalizeAvCode;

/// 标签↔番号关联（2026-12-09 用户令「他那些标签也要关联
/// 番号」）：作品标签（ltxlib/JavDB/站点详情回填的分类标
/// 签）与番号关联存储——详情补全、增量入库拿到标签时落
/// 本地覆盖层（SharedPreferences 一个键的 JSON，不写导入
/// 库本体，沿数据补全总原则），点标签按标签出同标签番号
/// 列表。番号键走 [normalizeAvCode] 归一，标签去空白去重。

/// 标签清洗：去首尾空白、去空、保序去重、上限 20。
List<String> cleanWorkTags(Iterable<String> tags) {
  final seen = <String>{};
  final out = <String>[];
  for (final raw in tags) {
    final tag = raw.trim();
    if (tag.isEmpty || !seen.add(tag)) continue;
    out.add(tag);
    if (out.length >= 20) break;
  }
  return out;
}

/// 标签-番号双向索引（纯逻辑，存储层在
/// [ActressTagCodeStore]）。
class TagCodeIndex {
  TagCodeIndex([Map<String, List<String>>? byCode])
    : _byCode = {
        for (final e in (byCode ?? const {}).entries)
          if (normalizeAvCode(e.key).isNotEmpty)
            normalizeAvCode(e.key): cleanWorkTags(e.value),
      };

  final Map<String, List<String>> _byCode;

  /// 记一部的标签（与已有合并去重）。返回是否真有新增。
  bool record(String code, Iterable<String> tags) {
    final key = normalizeAvCode(code);
    final cleaned = cleanWorkTags(tags);
    if (key.isEmpty || cleaned.isEmpty) return false;
    final before = _byCode[key] ?? const <String>[];
    final merged = cleanWorkTags([...before, ...cleaned]);
    if (merged.length == before.length) return false;
    _byCode[key] = merged;
    return true;
  }

  List<String> tagsForCode(String code) =>
      _byCode[normalizeAvCode(code)] ?? const [];

  /// 同标签番号（归一键，排序稳定）。
  List<String> codesForTag(String tag) {
    final wanted = tag.trim();
    if (wanted.isEmpty) return const [];
    return [
      for (final e in _byCode.entries)
        if (e.value.contains(wanted)) e.key,
    ]..sort();
  }

  /// 多标签 AND 筛选番号（筛选面板口径）；空选回全部番号。
  List<String> codesForTags(Iterable<String> tags) {
    final wanted = cleanWorkTags(tags).toSet();
    if (wanted.isEmpty) return _byCode.keys.toList()..sort();
    return [
      for (final e in _byCode.entries)
        if (wanted.every(e.value.contains)) e.key,
    ]..sort();
  }

  int get codeCount => _byCode.length;

  /// 全部标签及番号数（多到少）。
  List<(String, int)> tagCounts() {
    final counts = <String, int>{};
    for (final tags in _byCode.values) {
      for (final tag in tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return counts.entries.map((e) => (e.key, e.value)).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
  }

  Map<String, List<String>> toJson() => {
    for (final e in _byCode.entries) e.key: e.value,
  };

  factory TagCodeIndex.fromJson(Object? raw) {
    if (raw is! Map) return TagCodeIndex();
    return TagCodeIndex({
      for (final e in raw.entries)
        e.key.toString(): [
          for (final t in (e.value as List? ?? const [])) t.toString(),
        ],
    });
  }
}

/// 覆盖层存储：单例，串行读写，全部吞错（落库失败不挡
/// 详情/入库主链）。
class ActressTagCodeStore {
  ActressTagCodeStore._();
  static final ActressTagCodeStore shared = ActressTagCodeStore._();

  static const _prefsKey = 'actress_tag_code_index_v1';

  TagCodeIndex? _index;
  Future<void> _queue = Future.value();

  Future<TagCodeIndex> _load() async {
    final cached = _index;
    if (cached != null) return cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(_prefsKey) ?? '';
      _index = text.isEmpty
          ? TagCodeIndex()
          : TagCodeIndex.fromJson(jsonDecode(text));
    } catch (_) {
      _index = TagCodeIndex();
    }
    return _index!;
  }

  /// 补全/入库拿到标签时调用：番号关联落覆盖层。
  Future<void> recordTagsForCode(String code, Iterable<String> tags) {
    final cleaned = cleanWorkTags(tags);
    if (code.trim().isEmpty || cleaned.isEmpty) return Future.value();
    _queue = _queue.then((_) async {
      try {
        final index = await _load();
        if (!index.record(code, cleaned)) return;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsKey, jsonEncode(index.toJson()));
      } catch (_) {}
    });
    return _queue;
  }

  Future<List<String>> codesForTag(String tag) async =>
      (await _load()).codesForTag(tag);

  Future<List<String>> tagsForCode(String code) async =>
      (await _load()).tagsForCode(code);

  Future<TagCodeIndex> index() => _load();
}

/// 筛选面板分组（照 ltxlib：主题/角色/服装/体型/行为/
/// 玩法/其他）。关键词启发归组，未命中进「其他」——只作
/// 面板排布，不改标签本体。
const tagFilterGroups = ['全部', '主题', '角色', '服装', '体型', '行为', '玩法', '其他'];

const _groupKeywords = <String, List<String>>{
  '角色': [
    '妻',
    '夫',
    '女教师',
    '教师',
    '护士',
    '秘书',
    '女仆',
    '学生',
    '姐',
    '妹',
    '母',
    '女儿',
    'OL',
    '主妇',
    '处男',
    'M男',
  ],
  '服装': ['制服', '丝袜', '内衣', '泳装', '女仆装', '和服', '眼镜', '校服', '兔女郎'],
  '体型': ['巨乳', '贫乳', '美腿', '美尻', '熟女', '少女', '萝莉', '长身', '小个子'],
  '行为': ['口交', '手交', '骑乘', '后入', '正常位', '颜射', '中出', '潮吹', '接吻'],
  '玩法': ['SM', '调教', '束缚', '痴汉', '露出', '3P', '乱交', '按摩', '温泉', '催眠'],
  '主题': ['出轨', '恋', '企画', '美容院', '学校', '恶作剧', '真实', '流汗', '偷窥', '性骚扰', '女同'],
};

String tagFilterGroupOf(String tag) {
  for (final entry in _groupKeywords.entries) {
    if (entry.value.any(tag.contains)) return entry.key;
  }
  return '其他';
}
