// 数据库管理「更换播放源码链接」（一键换域名，2026-12-05
// 用户令）：who's 换域名后，旧库里的播放/封面/头像链接全指
// 着老域名打不开；在数据库管理页选库，把老域名的链接批量
// 换成新域名续命。
//
// 口径沿革（逐条照最新令）：
// - 14:24 初令：不许全库一键全换成一个域名（多域名库，如全
//   球丽影 7 个域名各是不同来源/CDN，全换会误伤全毁）。
// - 14:37 定版收窄：替换源**锁定 who's 老域名
//   [kWhosLegacyLinkHost] 一个**——域名清单里其他域名只展
//   示、不给替换入口，从根上杜绝误伤别家 CDN（streamfastpro、
//   eemmhh01 等一字不动）。库里没有这个老域名＝这个库不用
//   换，界面中文明示。
// - 字段覆盖＝所有含该老域名的列：不靠登记列名猜，盘点时
//   全表全列扫含 :// 的值抽 host 计数，播放列、封面列、头
//   像列以及任何其他 URL 列都自动覆盖（治「换完还残留 1
//   条」）；替换只动含老域名的行、只换 host（scheme/路径/
//   参数原样），按列报数。
// - 默认新域名＝在线库现用 [kWhosCurrentLinkHost]，用户可改。
//
// 安全底盘：执行前整文件备份（同目录 .bak，改坏能还原）；
// 改动在单个事务里完成，中途失败全回滚；先只读盘点确认老
// 域名在场才备份与动笔。外来库适配（actress_foreign_db
// .dart）的只读口径不受影响——换域名是独立的写操作功能。
// 本文件所有开库一律 singleInstance: false 自开自关，绝不
// 碰演员库主连接的共享句柄（2026-11-28 database_closed
// 实证口径，见 actress_database.dart _openDbAt 注释）。

import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'actress_foreign_db.dart';

/// who's 老播放域名：本功能唯一允许的替换源（14:37 定版）。
const String kWhosLegacyLinkHost = 'v-proxy.imgcaches.cc';

/// 在线库现用域名：新域名输入框的默认值（用户可改）。
const String kWhosCurrentLinkHost = 'v.hersav.me';

/// 一处链接列（表名＋列名，均为库内原始名）。
class LinkColumnRef {
  const LinkColumnRef(this.table, this.column);

  final String table;
  final String column;

  String get label => '$table.$column';
}

/// 盘点出的一种域名：它出现在哪些列、各列多少行（同一行
/// 同一列里出现多次只算一行——「条数」口径＝会被改动的行
/// 数，与替换计数同口径）。
class LinkDomainStat {
  const LinkDomainStat({required this.host, required this.rowsByColumn});

  /// 小写域名（不含端口）。
  final String host;

  /// 列（LinkColumnRef.label）→ 含该域名的行数。
  final Map<String, int> rowsByColumn;

  int get totalRows => rowsByColumn.values.fold(0, (sum, n) => sum + n);
}

/// 一次换域名的结果：只报这次换的域名与各字段条数。
class LinkHostSwapOutcome {
  const LinkHostSwapOutcome({
    required this.oldHost,
    required this.newHost,
    required this.changedByColumn,
    required this.backupPath,
    required this.needed,
  });

  final String oldHost;
  final String newHost;

  /// 列 → 实际改动的行数（顺序同扫描发现的列序）。
  final Map<String, int> changedByColumn;

  /// 执行前的整库备份文件路径；没执行（库里没有老域名）
  /// 时为 null。
  final String? backupPath;

  /// 库里有没有老域名（false＝这个库不用换，未动笔未备份）。
  final bool needed;

  int get totalChanged => changedByColumn.values.fold(0, (sum, n) => sum + n);
}

/// 链接 host 形态：scheme://[userinfo@]host[:port]，host
/// 至少含一个点（公网域名/IP 的实际形态）；盘点与替换共
/// 用同一条正则，保证「数出来的条数」与「能改的行」严格
/// 同口径。userinfo 段不许跨 `/`，免得把路径里的 @ 误认
/// 成 userinfo。
final RegExp _linkHostPattern = RegExp(
  r'(https?)://(?:[^@\s/:]+(?::[^@\s/]*)?@)?'
  r'([A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?'
  r'(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?)+)'
  r'(?::(\d{1,5}))?',
  caseSensitive: false,
);

/// 从一格值里抽出全部 http(s) 链接的 host（小写、去重保
/// 序）。磁力、相对地址、纯文本抽不出（回空），与替换口径
/// 一致：抽不出的值永远不会被改。
List<String> extractHttpHosts(String cell) {
  if (!cell.contains('://')) return const [];
  final out = <String>[];
  final seen = <String>{};
  for (final match in _linkHostPattern.allMatches(cell)) {
    final host = match.group(2)!.toLowerCase();
    if (seen.add(host)) out.add(host);
  }
  return out;
}

/// 把一格值里 [oldHost] 的链接换成 [newHost]：命中后整段
/// authority 换新——只换 host 本体、**老端口不保留**（新域
/// 名不带端口，老端口是老源站的、带过去没意义，与鸿蒙影
/// 视定版同口径）；scheme（含大小写）、userinfo、路径、查
/// 询、片段、多链接格里的分隔符与其他域名全部原样。变体
/// 形态照样命中：大写 host、域名后带空格、无路径整段就是
/// 域名、一字段多集（用户实测「残留 1 条」的根因正是这
/// 些变体，字面替换会漏）。没有可换处回 null（＝不改）。
String? rewriteCellLinkHost(
  String cell, {
  required String oldHost,
  required String newHost,
}) {
  if (!cell.contains('://')) return null;
  final old = oldHost.toLowerCase();
  final pattern = RegExp(
    '((?:https?)://)((?:[^@\\s/:]+(?::[^@\\s/]*)?@)?)'
    '${RegExp.escape(old)}(?::\\d{1,5})?'
    r'(?![A-Za-z0-9\-.:])',
    caseSensitive: false,
  );
  var changed = false;
  final result = cell.replaceAllMapped(pattern, (match) {
    changed = true;
    return '${match.group(1)}${match.group(2)}$newHost';
  });
  return changed ? result : null;
}

/// 用户填的新域名归一：接受裸域名（example.com）或完整
/// 地址（https://example.com/任何路径——只取 host）。输
/// 入里带了端口也只取 host：新域名不带端口（定版口径，
/// 见 [rewriteCellLinkHost]）。回 null＝输入不是一个能用
/// 的域名（空、含空格、怪 scheme、端口非法等）。
String? parseNewHostInput(String raw) {
  var text = raw.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  final lower = text.toLowerCase();
  if (lower.startsWith('https://')) {
    text = text.substring(8);
  } else if (lower.startsWith('http://')) {
    text = text.substring(7);
  } else if (text.contains('://')) {
    return null;
  }
  final cut = text.indexOf(RegExp(r'[/?#]'));
  if (cut >= 0) text = text.substring(0, cut);
  if (text.isEmpty) return null;
  var host = text;
  final colon = text.lastIndexOf(':');
  if (colon >= 0) {
    final port = int.tryParse(text.substring(colon + 1));
    if (port == null || port <= 0 || port > 65535) return null;
    host = text.substring(0, colon);
  }
  host = host.toLowerCase();
  final valid = RegExp(
    r'^[a-z0-9]([a-z0-9\-]*[a-z0-9])?'
    r'(\.[a-z0-9]([a-z0-9\-]*[a-z0-9])?)+$',
  ).hasMatch(host);
  return valid ? host : null;
}

/// 库格式中文名（弹窗展示用）：口径同 actress_foreign_db
/// 的指纹判定——自家格式优先、外来适配命中记格式名、都
/// 不命中记未识别。只用于显示，不决定能不能换（能不能换
/// 只看库里有没有老域名）。
String linkDbFormatName(ForeignDbFingerprint fingerprint) {
  if (isOwnLibraryFingerprint(fingerprint)) return '自家格式库';
  final adapter = foreignAdapterFor(fingerprint);
  if (adapter != null) return adapter.formatName;
  return '未识别格式';
}

/// 换域名引擎：盘点（只读）＋执行（先备份、单事务逐列换）。
class ActressDbLinkRewriter {
  const ActressDbLinkRewriter();

  static const _batchSize = 2000;

  /// 备份文件名：原名＋.bak（已存在同名备份时加时间戳，
  /// 不覆盖旧备份）。
  static Future<String> backupLibraryFile(String dbPath) async {
    final source = File(dbPath);
    var candidate = '$dbPath.bak';
    if (await File(candidate).exists()) {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-');
      candidate = '$dbPath.$stamp.bak';
    }
    await source.copy(candidate);
    return candidate;
  }

  /// 只读盘点一份库的全部链接域名（按路径开只读库、扫完
  /// 关库）。排序：who's 老域名在前，其余按条数多在前。
  Future<List<LinkDomainStat>> scanByPath(String dbPath) async {
    final db = await openDatabase(dbPath, readOnly: true, singleInstance: false);
    try {
      return await scan(db);
    } finally {
      await db.close();
    }
  }

  /// 在已打开的库上盘点：全表全列分批扫含 :// 的值，逐
  /// 格抽 host 计数。单列扫不动（WITHOUT ROWID 表等）跳
  /// 过该列，不挡整份盘点。
  Future<List<LinkDomainStat>> scan(Database db) async {
    final byHost = await _scanAll(db);
    final stats = [
      for (final entry in byHost.entries)
        LinkDomainStat(
          host: entry.key,
          rowsByColumn: {
            for (final column in entry.value.entries)
              column.key.label: column.value,
          },
        ),
    ];
    stats.sort((a, b) {
      final aLegacy = a.host == kWhosLegacyLinkHost ? 0 : 1;
      final bLegacy = b.host == kWhosLegacyLinkHost ? 0 : 1;
      if (aLegacy != bLegacy) return aLegacy - bLegacy;
      final byCount = b.totalRows.compareTo(a.totalRows);
      return byCount != 0 ? byCount : a.host.compareTo(b.host);
    });
    return stats;
  }

  /// 盘点内核：域名 → 列 → 行数（列用 [LinkColumnRef] 原
  /// 对象，不经字符串标签往返，免得表名带点时拆错）。
  Future<Map<String, Map<LinkColumnRef, int>>> _scanAll(Database db) async {
    final fingerprint = await ForeignDbFingerprint.read(db);
    final byHost = <String, Map<LinkColumnRef, int>>{};
    for (final table in fingerprint.tableNames) {
      for (final column in fingerprint.tables[table]!) {
        final ref = LinkColumnRef(table, column);
        try {
          await _scanColumn(db, table, column, (host) {
            final perColumn = byHost[host] ??= <LinkColumnRef, int>{};
            perColumn[ref] = (perColumn[ref] ?? 0) + 1;
          });
        } catch (_) {
          // 这一列扫不动就跳过：盘点是展示＋定列用，缺一列
          // 也比整份功能不可用强；执行阶段只动盘点命中的列。
        }
      }
    }
    return byHost;
  }

  Future<void> _scanColumn(
    DatabaseExecutor db,
    String table,
    String column,
    void Function(String host) onHost,
  ) async {
    final t = table.replaceAll('"', '""');
    final c = column.replaceAll('"', '""');
    var lastRowId = 0;
    while (true) {
      final rows = await db.rawQuery(
        'SELECT rowid AS __rid, "$c" AS __v FROM "$t" '
        'WHERE "$c" LIKE \'%://%\' AND rowid > ? '
        'ORDER BY rowid LIMIT ?',
        [lastRowId, _batchSize],
      );
      if (rows.isEmpty) return;
      for (final row in rows) {
        lastRowId = (row['__rid'] as num?)?.toInt() ?? lastRowId;
        final value = row['__v']?.toString() ?? '';
        for (final host in extractHttpHosts(value)) {
          onHost(host);
        }
      }
      if (rows.length < _batchSize) return;
    }
  }

  /// 本功能的定版入口：把库里的 who's 老域名
  /// [kWhosLegacyLinkHost] 换成用户填的新域名。
  Future<LinkHostSwapOutcome> swapWhosLegacyHost({
    required String dbPath,
    required String newHostInput,
  }) => swapHost(
    dbPath: dbPath,
    oldHost: kWhosLegacyLinkHost,
    newHostInput: newHostInput,
  );

  /// 执行：只换 [oldHost] 一个域名、其余域名一字不动。
  ///
  /// **替换源在数据层锁死**（与鸿蒙影视定版同口径，不只靠
  /// 界面挡）：不点名 [oldHost] 时默认只换 who's 老域名；
  /// 点名任何别家域名直接中文拒绝、一行不动库。
  ///
  /// 流程：锁校验 → 归一新域名（不对抛 FormatException
  /// 中文）→ 只读盘点定列（老域名不在场回 needed=false，
  /// 不备份不动笔）→ 整文件备份 → 改写在单个事务内逐列
  /// 完成，任一步失败全回滚、原库保持原样。
  Future<LinkHostSwapOutcome> swapHost({
    required String dbPath,
    String oldHost = kWhosLegacyLinkHost,
    required String newHostInput,
  }) async {
    final old = oldHost.toLowerCase();
    if (old != kWhosLegacyLinkHost) {
      throw FormatException(
        '只换 who\'s 老域名 $kWhosLegacyLinkHost，'
        '其他域名是别家来源、不能换',
      );
    }
    final newHost = parseNewHostInput(newHostInput);
    if (newHost == null) {
      throw const FormatException('新域名不对：填域名本身就行（如 v.hersav.me）');
    }
    if (newHost == old) {
      throw const FormatException('新域名和旧域名一样，不用换');
    }
    final probe = await openDatabase(dbPath, readOnly: true, singleInstance: false);
    Map<LinkColumnRef, int> legacyColumns;
    try {
      legacyColumns = (await _scanAll(probe))[old] ?? const {};
    } finally {
      await probe.close();
    }
    if (legacyColumns.isEmpty) {
      return LinkHostSwapOutcome(
        oldHost: old,
        newHost: newHost,
        changedByColumn: const {},
        backupPath: null,
        needed: false,
      );
    }
    final targets = legacyColumns.keys.toList();
    final backupPath = await backupLibraryFile(dbPath);
    final db = await openDatabase(dbPath, singleInstance: false);
    try {
      await db.execute('PRAGMA busy_timeout = 5000');
      final changed = <String, int>{};
      await db.transaction((txn) async {
        for (final target in targets) {
          changed[target.label] = await _rewriteColumn(
            txn,
            target,
            oldHost: old,
            newHost: newHost,
          );
        }
      });
      return LinkHostSwapOutcome(
        oldHost: old,
        newHost: newHost,
        changedByColumn: changed,
        backupPath: backupPath,
        needed: true,
      );
    } finally {
      await db.close();
    }
  }

  Future<int> _rewriteColumn(
    DatabaseExecutor db,
    LinkColumnRef target, {
    required String oldHost,
    required String newHost,
  }) async {
    final t = target.table.replaceAll('"', '""');
    final c = target.column.replaceAll('"', '""');
    var count = 0;
    var lastRowId = 0;
    while (true) {
      final rows = await db.rawQuery(
        'SELECT rowid AS __rid, "$c" AS __v FROM "$t" '
        'WHERE "$c" LIKE \'%://%\' AND rowid > ? '
        'ORDER BY rowid LIMIT ?',
        [lastRowId, _batchSize],
      );
      if (rows.isEmpty) return count;
      for (final row in rows) {
        final rid = (row['__rid'] as num?)?.toInt();
        if (rid == null) continue;
        lastRowId = rid;
        final value = row['__v']?.toString() ?? '';
        final rewritten = rewriteCellLinkHost(
          value,
          oldHost: oldHost,
          newHost: newHost,
        );
        if (rewritten == null) continue;
        count += await db.rawUpdate(
          'UPDATE "$t" SET "$c" = ? WHERE rowid = ?',
          [rewritten, rid],
        );
      }
      if (rows.length < _batchSize) return count;
    }
  }
}

/// 只读探一份库的格式中文名（弹窗标题行展示用）。
Future<String> probeLinkDbFormatName(String dbPath) async {
  final db = await openDatabase(dbPath, readOnly: true, singleInstance: false);
  try {
    return linkDbFormatName(await ForeignDbFingerprint.read(db));
  } finally {
    await db.close();
  }
}
