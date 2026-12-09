import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_item.dart';
import 'drama_site_content.dart';
import 'library_store.dart';

/// 内容过滤屏蔽（2026-12-09 用户令，逻辑学自 Momomo79 增强助手
/// 的过滤模块，代码自写）：关键词 / 番号前缀（整厂牌）/ 女优
/// 黑名单（简繁日异体字归一）/ 最短时长 / 已看隐藏，命中默认
/// 隐藏，弱化模式改为半透明灰度保留占位。设置页「内容过滤」
/// 管理，切换即时生效+持久化；名单为空且开关全关时零影响。
enum ContentFilterVerdict { keep, hide, weaken}

class ContentFilterConfig {
final bool enabled;
final List<String> keywords;
final List<String> codePrefixes;
final List<String> actresses;

/// 最短时长（分钟），0=不限。时长解析不到的条目不误伤。
final int minDurationMinutes;
final bool hideWatched;

/// 弱化模式：命中不隐藏，卡片半透明灰度。
final bool weaken;

const ContentFilterConfig({
this.enabled = true,
this.keywords = const [],
this.codePrefixes = const [],
this.actresses = const [],
this.minDurationMinutes = 0,
this.hideWatched = false,
this.weaken = false,
});

bool get isActive =>
enabled &&
(keywords.isNotEmpty ||
codePrefixes.isNotEmpty ||
actresses.isNotEmpty ||
minDurationMinutes > 0 ||
hideWatched);

ContentFilterConfig copyWith({
bool? enabled,
List<String>? keywords,
List<String>? codePrefixes,
List<String>? actresses,
int? minDurationMinutes,
bool? hideWatched,
bool? weaken,
}) => ContentFilterConfig(
enabled: enabled?? this.enabled,
keywords: keywords?? this.keywords,
codePrefixes: codePrefixes?? this.codePrefixes,
actresses: actresses?? this.actresses,
minDurationMinutes: minDurationMinutes?? this.minDurationMinutes,
hideWatched: hideWatched?? this.hideWatched,
weaken: weaken?? this.weaken,
);

Map<String, dynamic> toJson() => {
'enabled': enabled,
'keywords': keywords,
'codePrefixes': codePrefixes,
'actresses': actresses,
'minDurationMinutes': minDurationMinutes,
'hideWatched': hideWatched,
'weaken': weaken,
};

factory ContentFilterConfig.fromJson(Map<String, dynamic> json) {
List<String> list(String key) => [
for (final v in ((json[key] as List?) ?? const []))
if (v.toString().trim().isNotEmpty) v.toString().trim(),
];
return ContentFilterConfig(
enabled: json['enabled']!= false,
keywords: list('keywords'),
codePrefixes: list('codePrefixes'),
actresses: list('actresses'),
minDurationMinutes:
(json['minDurationMinutes'] as num?)?.toInt()?? 0,
hideWatched: json['hideWatched'] == true,
weaken: json['weaken'] == true,
);
}
}

/// 简繁日异体字归一表（女优名常见字，异体→统一形）。
const _variantPairs =
    '沢泽 澤泽 桜樱 櫻樱 恵惠 亜亚 亞亚 遙遥 凜凛 咲笑 姫姬 夢梦'
    '戀恋 愛爱 麗丽 華华 葉叶 織织 綾绫 緒绪 鈴铃 響响 詩诗 繪绘'
    '優优 憂忧 涼凉 楓枫 結结 純纯 實实 裏里 紀纪 紗纱 長长 門门'
    '關关 開开 時时 間间 現现 國国 東东 車车 馬马 風风 雲云 電电'
    '話话 語语 說说 讀读 寫写 聽听 見见 觀观 覺觉 親亲 兒儿 頭头'
    '發发 臉脸 头发 島岛 嶋岛 嵜崎 濱浜 辺边 邊边 邉边 斉齐 齊齐'
    '斎斋 齋斋 龍龙 竜龙 亀龟 龜龟 壽寿 徳德';

final Map<String, String> _variantMap = () {
final map = <String, String>{};
for (final pair in _variantPairs.split(' ')) {
final chars = pair.runes.map(String.fromCharCode).toList();
if (chars.length == 2) map[chars[0]] = chars[1];
}
return map;
}();

/// 名称归一：全角转半角、异体字统一、去空格标点、小写。
String normalizeFilterName(String input) {
final buf = StringBuffer();
for (final rune in input.runes) {
var ch = String.fromCharCode(rune);
if (rune >= 0xFF01 && rune <= 0xFF5E) {
ch = String.fromCharCode(rune - 0xFEE0);
}
ch = _variantMap[ch]?? ch;
if (RegExp(r'[\s\-_·・.,，。/\\|()（）\[\]]').hasMatch(ch)) continue;
buf.write(ch.toLowerCase());
}
return buf.toString();
}

final _codeRe = RegExp(r'([A-Za-z]{2,10}\d?)(?:[-_ ][A-Za-z]{2,5})?[-_ ]?(\d{2,5})');

/// 从标题/id 提取番号前缀（大写字母段），无番号返回空表。
List<String> extractCodePrefixes(String text) => [
for (final m in _codeRe.allMatches(text)) m.group(1)!.toUpperCase(),
];

/// 从备注/角标文本解析时长分钟数，解析不到返回 null（不误伤）。
int? parseDurationMinutes(String text) {
if (text.trim().isEmpty) return null;
final hms = RegExp(r'(\d+):(\d{1,2})(?::(\d{1,2}))?').firstMatch(text);
if (hms!= null) {
final a = int.parse(hms.group(1)!);
final b = int.parse(hms.group(2)!);
final c = hms.group(3);
// a:b:c=时:分:秒；a:b 且 a 较大按分:秒。
return c!= null? a * 60 + b: (a >= 10? a: a * 60 + b);
}
final hm = RegExp(r'(\d+)\s*(?:小时|小時|h)\s*(?:(\d+)\s*(?:分钟|分鐘|分|min))?')
.firstMatch(text);
if (hm!= null) {
return int.parse(hm.group(1)!) * 60 +
(hm.group(2)!= null? int.parse(hm.group(2)!): 0);
}
final m = RegExp(r'(\d+)\s*(?:分钟|分鐘|min|分)').firstMatch(text);
if (m!= null) return int.parse(m.group(1)!);
return null;
}

class ContentFilter {
ContentFilter._();

/// 单条判定。[watched] 由调用方按历史集合给出。
static ContentFilterVerdict verdict(
ContentFilterConfig config, {
required String title,
String id = '',
String author = '',
String category = '',
String remark = '',
bool watched = false,
}) {
if (!config.isActive) return ContentFilterVerdict.keep;
var hit = false;
if (config.hideWatched && watched) hit = true;
if (!hit && config.keywords.isNotEmpty) {
final hay = '$title $category $remark'.toLowerCase();
hit = config.keywords.any(
(k) => k.trim().isNotEmpty && hay.contains(k.trim().toLowerCase()),
);
}
if (!hit && config.codePrefixes.isNotEmpty) {
final prefixes = [
...extractCodePrefixes(title),
...extractCodePrefixes(id),
];
hit = config.codePrefixes.any((raw) {
final p = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
return p.isNotEmpty && prefixes.any((c) => c.startsWith(p));
});
}
if (!hit && config.actresses.isNotEmpty) {
final hay = normalizeFilterName('$title $author');
hit = config.actresses.any((raw) {
final name = normalizeFilterName(raw);
return name.length >= 2 && hay.contains(name);
});
}
if (!hit && config.minDurationMinutes > 0) {
final minutes = parseDurationMinutes(remark);
if (minutes!= null && minutes < config.minDurationMinutes) hit = true;
}
if (!hit) return ContentFilterVerdict.keep;
return config.weaken
? ContentFilterVerdict.weaken
: ContentFilterVerdict.hide;
}

static ContentFilterVerdict verdictForItem(
ContentFilterConfig config,
MediaItem item, {
Set<String> watchedIds = const {},
}) => verdict(
config,
title: item.title,
id: item.id,
author: '${item.author} ${item.actressAvatarName}',
category: item.categoryLabel,
remark: '${item.ep} ${item.badge}',
watched:
watchedIds.contains(item.id) ||
(item.seriesId!= null && watchedIds.contains(item.seriesId)),
);

static ContentFilterVerdict verdictForSiteItem(
ContentFilterConfig config,
DramaSiteItem item, {
Set<String> watchedIds = const {},
}) => verdict(
config,
title: item.title,
id: item.id,
author: item.isActressFolder? item.title: '',
category: item.category,
remark: item.remark,
watched: watchedIds.contains(item.id),
);

/// 列表级隐藏（弱化条目保留占位，由卡片灰度呈现）。
static List<MediaItem> visibleItems(
ContentFilterConfig config,
List<MediaItem> items, {
Set<String> watchedIds = const {},
}) {
if (!config.isActive || config.weaken) return items;
return [
for (final item in items)
if (verdictForItem(config, item, watchedIds: watchedIds)!=
ContentFilterVerdict.hide)
item,
];
}

static List<DramaSiteItem> visibleSiteItems(
ContentFilterConfig config,
List<DramaSiteItem> items, {
Set<String> watchedIds = const {},
}) {
if (!config.isActive || config.weaken) return items;
return [
for (final item in items)
if (verdictForSiteItem(config, item, watchedIds: watchedIds)!=
ContentFilterVerdict.hide)
item,
];
}
}

class ContentFilterPreferences {
ContentFilterPreferences._();

static final ContentFilterPreferences instance = ContentFilterPreferences._();

static const _key = 'content_filter_v1';

final ValueNotifier<ContentFilterConfig> config =
ValueNotifier<ContentFilterConfig>(const ContentFilterConfig());

/// 已看 id 集合缓存（历史快照），列表判定共用，避免逐卡读库。
Set<String> watchedIds = const {};

bool _loaded = false;

Future<void> load() async {
if (_loaded) return;
_loaded = true;
try {
final sp = await SharedPreferences.getInstance();
final raw = sp.getString(_key);
if (raw!= null && raw.isNotEmpty) {
config.value = ContentFilterConfig.fromJson(
jsonDecode(raw) as Map<String, dynamic>,
);
}
} catch (_) {
// 偏好读坏按默认（空名单零影响），不挡列表。
}
refreshWatched();
}

void refreshWatched() {
try {
if (!LibraryStore.instance.isInitialized) return;
watchedIds = {
for (final e in LibraryStore.instance.historySnapshot())
if ((e['id']?? '').toString().isNotEmpty) e['id'].toString(),
};
} catch (_) {
// 历史读不到时已看隐藏不生效，其余过滤照常。
}
}

@visibleForTesting
void resetForTest() {
_loaded = false;
config.value = const ContentFilterConfig();
watchedIds = const {};
}

Future<void> set(ContentFilterConfig value) async {
config.value = value;
if (value.hideWatched) refreshWatched();
try {
final sp = await SharedPreferences.getInstance();
await sp.setString(_key, jsonEncode(value.toJson()));
} catch (_) {
// 本会话值已生效，仅持久化失败。
}
}
}
