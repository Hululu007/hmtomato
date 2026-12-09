import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress_magnet_enrich.dart';
import 'actress_models.dart' show canonicalAvCodeKey;

/// 演员库磁力增量入库（2026-12-09 用户令）：在导入库基础上
/// 增量新增磁力作品——粘贴磁力自动提番号→补全链（本地同
/// 番号关联→JavDB）取标题/封面/女优→存本地增量覆盖层
/// （SharedPreferences 单键 JSON，照 MagnetEnrich 口径），
/// **导入库本体不动**；新增作品与导入库混排进总流，点播走
/// 详情页磁力线路（115 离线）。导出/备份带增量：[exportJson]
/// 产出增量包，[importJson] 可回灌（换机/重装恢复）。

/// 一条增量磁力作品。
class MagnetImportRecord {
  const MagnetImportRecord({
    required this.magnet,
    required this.hash,
    this.code = '',
    this.title = '',
    this.cover = '',
    this.actresses = const [],
    this.source = '',
    this.atMs = 0,
  });

  final String magnet;

  /// btih 哈希（小写），增量层主键去重。
  final String hash;
  final String code;
  final String title;
  final String cover;
  final List<String> actresses;

  /// 补全来源：'local' / 'javdb' / ''（未补到，只有磁力本身）。
  final String source;
  final int atMs;

  String get displayTitle =>
      title.isNotEmpty ? title : (code.isNotEmpty ? code : hash);

  Map<String, dynamic> toJson() => {
    'm': magnet,
    'h': hash,
    'code': code,
    't': title,
    'c': cover,
    'a': actresses,
    's': source,
    'at': atMs,
  };

  factory MagnetImportRecord.fromJson(Map<String, dynamic> json) =>
      MagnetImportRecord(
        magnet: (json['m'] as String?) ?? '',
        hash: (json['h'] as String?) ?? '',
        code: (json['code'] as String?) ?? '',
        title: (json['t'] as String?) ?? '',
        cover: (json['c'] as String?) ?? '',
        actresses: [
          for (final row in (json['a'] as List?) ?? const [])
            if (row != null) row.toString(),
        ],
        source: (json['s'] as String?) ?? '',
        atMs: (json['at'] as num?)?.toInt() ?? 0,
      );
}

/// 从粘贴文本提取全部磁力链接（混合文本/多行/空格分隔，
/// 按哈希去重，保留原序）。
List<String> extractMagnetUrls(String text) {
  final seen = <String>{};
  final out = <String>[];
  for (final match in RegExp(
    r'magnet:\?[^\s<>"'
    "'"
    r']+',
    caseSensitive: false,
  ).allMatches(text)) {
    final url = match.group(0)!.trim();
    final hash = magnetHashOf(url);
    if (hash.isEmpty || !seen.add(hash)) continue;
    out.add(url);
  }
  return out;
}

/// 磁力 btih 哈希（小写）；提不出回空。
String magnetHashOf(String magnet) {
  final match = RegExp(
    r'xt=urn:btih:([a-zA-Z0-9]+)',
    caseSensitive: false,
  ).firstMatch(magnet);
  return (match?.group(1) ?? '').toLowerCase();
}

/// 磁力 dn 显示名（解码后）；没有回空。
String magnetDisplayName(String magnet) {
  final match = RegExp(r'[?&]dn=([^&]+)').firstMatch(magnet);
  if (match == null) return '';
  try {
    return Uri.decodeQueryComponent(match.group(1)!).trim();
  } catch (_) {
    return match.group(1)!.trim();
  }
}

/// 一次导入的结论计数。
typedef MagnetImportOutcome = ({
  int added,
  int enriched,
  int duplicate,
  int invalid,
});

/// 增量覆盖层存储 + 导入服务。
class MagnetImportStore extends ChangeNotifier {
  MagnetImportStore({
    MagnetEnrichLookup? localLookup,
    MagnetEnrichLookup? onlineLookup,
    Future<SharedPreferences> Function()? prefsLoader,
    DateTime Function()? now,
  }) : _localLookup = localLookup ?? magnetEnrichFromLocalDb,
       _onlineLookup = onlineLookup ?? magnetEnrichFromJavdb,
       _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
       _now = now ?? DateTime.now;

  static final MagnetImportStore instance = MagnetImportStore();

  static const _prefsKey = 'actress_magnet_import_v1';
  static const _maxRecords = 20000;

  final MagnetEnrichLookup _localLookup;
  final MagnetEnrichLookup _onlineLookup;
  final Future<SharedPreferences> Function() _prefsLoader;
  final DateTime Function() _now;

  final Map<String, MagnetImportRecord> _records = {};
  bool _loaded = false;
  Future<void>? _loading;

  /// 全部增量作品（新入库在前，混排总流用）。
  List<MagnetImportRecord> get records {
    final list = _records.values.toList()
      ..sort((a, b) => b.atMs.compareTo(a.atMs));
    return list;
  }

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= () async {
      try {
        final prefs = await _prefsLoader();
        final raw = prefs.getString(_prefsKey);
        if (raw != null && raw.isNotEmpty) {
          _absorb(jsonDecode(raw));
        }
      } catch (_) {}
      _loaded = true;
      _loading = null;
      notifyListeners();
    }();
  }

  int _absorb(Object? doc) {
    var added = 0;
    if (doc is Map) {
      final rows = doc['records'];
      if (rows is List) {
        for (final row in rows) {
          if (row is! Map) continue;
          final record = MagnetImportRecord.fromJson(
            Map<String, dynamic>.from(row),
          );
          if (record.hash.isEmpty || record.magnet.isEmpty) continue;
          if (!_records.containsKey(record.hash)) added++;
          _records[record.hash] = record;
        }
      }
    }
    return added;
  }

  Future<void> _save() async {
    try {
      if (_records.length > _maxRecords) {
        final sorted = records;
        for (final old in sorted.skip(_maxRecords)) {
          _records.remove(old.hash);
        }
      }
      final prefs = await _prefsLoader();
      await prefs.setString(_prefsKey, exportJson());
    } catch (_) {}
  }

  /// 导出增量包（备份/换机带增量）。
  String exportJson() => jsonEncode({
    'kind': 'actress_magnet_import',
    'version': 1,
    'records': [for (final r in records) r.toJson()],
  });

  /// 回灌增量包，返回新增条数。
  Future<int> importJson(String raw) async {
    await ensureLoaded();
    final added = _absorb(jsonDecode(raw));
    await _save();
    notifyListeners();
    return added;
  }

  /// 按番号查增量层磁力（详情页磁力线路并入）。
  Future<List<String>> magnetUrlsForCode(String code) async {
    await ensureLoaded();
    final key = canonicalAvCodeKey(code);
    return [
      for (final r in _records.values)
        if (canonicalAvCodeKey(r.code) == key) r.magnet,
    ];
  }

  /// 粘贴文本批量入库：提磁力→提番号→补全→落增量层。
  /// 补不到信息也入库（只有磁力+番号/文件名），不编造。
  Future<MagnetImportOutcome> importText(String text) async {
    await ensureLoaded();
    final urls = extractMagnetUrls(text);
    var added = 0, enriched = 0, duplicate = 0;
    for (final url in urls) {
      final hash = magnetHashOf(url);
      if (_records.containsKey(hash)) {
        duplicate++;
        continue;
      }
      final name = magnetDisplayName(url);
      final code = magnetWorkCode(vodId: hash, title: name) ?? '';
      var record = MagnetImportRecord(
        magnet: url,
        hash: hash,
        code: code,
        title: name,
        atMs: _now().millisecondsSinceEpoch,
      );
      if (code.isNotEmpty) {
        final hit = await _localLookup(code) ?? await _onlineLookup(code);
        if (hit != null) {
          enriched++;
          record = MagnetImportRecord(
            magnet: url,
            hash: hash,
            code: code,
            title: hit.title.isNotEmpty ? hit.title : name,
            cover: hit.cover,
            actresses: hit.actresses,
            source: hit.source,
            atMs: record.atMs,
          );
        }
      }
      _records[hash] = record;
      added++;
    }
    if (added > 0) {
      await _save();
      notifyListeners();
    }
    return (
      added: added,
      enriched: enriched,
      duplicate: duplicate,
      invalid: urls.isEmpty ? 1 : 0,
    );
  }

  Future<void> remove(String hash) async {
    await ensureLoaded();
    if (_records.remove(hash) != null) {
      await _save();
      notifyListeners();
    }
  }
}
