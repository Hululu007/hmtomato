import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'pan_media_wall.dart';
import 'pan_scrape_archive.dart' show panCategoryLabel;

/// 网盘 .strm 虚拟分类库（2026-12-12 用户令，12.89）：
/// 刮削到的视频生成 .strm 式虚拟条目，按刮削真实类别
/// （类别/女优/片商）组织，存进 app 本地数据库
/// `pan_strm_virtual.db` 的 `strm_entries` 表——与导入库
/// 同体系同显示，但**不改写导入库原文件**（只读口径与
/// 凡人/火蚁共享库不单边改动都不破），也**不移动、不
/// 改名网盘真实文件**，纯虚拟组织。
///
/// 条目 `strm_uri` 形如 `cloud://<网盘>/<条目id>`，指向
/// 网盘文件；点开走既有种条目直达详情路解析网盘直链播
/// （与墙卡/首页推荐同一路），文件已删/未登录时详情侧
/// 诚实报错。同步是全量重建：刮削新增自动进、已删文件
/// 的死条目自动清，不留悬空指向。重启后条目在库里仍在。
class PanStrmVirtualEntry {
  const PanStrmVirtualEntry({
    required this.itemKey,
    required this.providerId,
    required this.itemId,
    required this.fileName,
    required this.title,
    required this.cover,
    required this.categoryId,
    required this.actresses,
    required this.maker,
    required this.code,
  });

  final String itemKey;
  final String providerId;
  final String itemId;
  final String fileName;
  final String title;
  final String cover;
  final String categoryId;
  final List<String> actresses;
  final String maker;
  final String code;

  String get categoryLabel => panCategoryLabel(categoryId);
  String get strmUri => 'cloud://$providerId/$itemId';

  Map<String, Object?> toRow(int updatedAtMs) => {
    'item_key': itemKey,
    'provider_id': providerId,
    'item_id': itemId,
    'file_name': fileName,
    'title': title,
    'cover': cover,
    'category_id': categoryId,
    'category_label': categoryLabel,
    'actresses': jsonEncode(actresses),
    'maker': maker,
    'code': code,
    'strm_uri': strmUri,
    'updated_at': updatedAtMs,
  };
}

/// 从组墙数据生成虚拟条目（纯函数）：只收刮到成果的视频
/// （文件夹/未识别/广告组不进），按 identityKey 去重。
List<PanStrmVirtualEntry> buildPanStrmVirtualEntries(PanMediaWallData wall) {
  final seen = <String>{};
  return [
    for (final entry in [
      ...wall.recent,
      for (final group in wall.groups) ...group.entries,
    ])
      if (entry.scraped &&
          !entry.isFolder &&
          entry.fileName.isNotEmpty &&
          seen.add(entry.identityKey))
        PanStrmVirtualEntry(
          itemKey: entry.itemKey,
          providerId: entry.providerId,
          itemId: entry.itemId,
          fileName: entry.fileName,
          title: entry.title,
          cover: entry.cover,
          categoryId: entry.categoryId,
          actresses: entry.meta?.actresses ?? const [],
          maker: entry.meta?.maker ?? '',
          code: entry.meta?.code ?? '',
        ),
  ];
}

/// 虚拟分类分组（纯函数）：类别/女优/片商三维度，只出
/// 数据里真有的组，不编维度。
Map<String, List<PanStrmVirtualEntry>> groupPanStrmVirtualEntries(
  List<PanStrmVirtualEntry> entries, {
  required String dimension,
}) {
  final groups = <String, List<PanStrmVirtualEntry>>{};
  for (final entry in entries) {
    final keys = switch (dimension) {
      'actress' => entry.actresses,
      'maker' => entry.maker.isEmpty ? const <String>[] : [entry.maker],
      _ => [entry.categoryLabel],
    };
    for (final key in keys) {
      if (key.trim().isEmpty) continue;
      groups.putIfAbsent(key, () => []).add(entry);
    }
  }
  return groups;
}

/// app 本地虚拟分类库（sqflite，独立库文件，不碰导入库）。
class PanStrmVirtualLibrary {
  PanStrmVirtualLibrary._();
  static final PanStrmVirtualLibrary instance = PanStrmVirtualLibrary._();

  static const dbName = 'pan_strm_virtual.db';
  static const tableName = 'strm_entries';

  Database? _db;

  Future<Database> _open() async {
    final existing = _db;
    if (existing != null) return existing;
    final db = await openDatabase(
      dbName,
      version: 1,
      onCreate: (db, version) => db.execute(
        'CREATE TABLE $tableName ('
        'item_key TEXT PRIMARY KEY, provider_id TEXT, item_id TEXT, '
        'file_name TEXT, title TEXT, cover TEXT, category_id TEXT, '
        'category_label TEXT, actresses TEXT, maker TEXT, code TEXT, '
        'strm_uri TEXT, updated_at INTEGER)',
      ),
    );
    _db = db;
    return db;
  }

  /// 全量同步：以当前刮削成果为准重建表（新增进、已删清）。
  /// 失败静默（虚拟库是组织层，不挡墙面与播放）。
  Future<int> syncFromWall(PanMediaWallData wall) async {
    try {
      final entries = buildPanStrmVirtualEntries(wall);
      final db = await _open();
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.transaction((txn) async {
        await txn.delete(tableName);
        final batch = txn.batch();
        for (final entry in entries) {
          batch.insert(
            tableName,
            entry.toRow(now),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
      return entries.length;
    } catch (_) {
      return -1;
    }
  }

  Future<int> count() async {
    try {
      final db = await _open();
      final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $tableName');
      return (rows.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return -1;
    }
  }
}
