/// 种子目录自动扫描（2026-12-12 用户补充口径：自动扫描
/// 手机根目录 /storage/emulated/0/MYTV/种子/）。
///
/// 进 115 离线页自动扫该目录下 .torrent，解析 infohash
/// 自动提交离线；处理过的文件记住（文件签名表），下次进页
/// 只处理新种子/变过的文件，不重复提交、不刷屏。手动选
/// 文件入口保留作兜底（见离线页「导入种子文件」）。
///
/// 目录不存在：有全部文件访问权限就顺手建好并提示放种子
/// 到该路径；没权限读不到如实提示（不假装扫过），页面给
/// 「获取全部文件权限」按钮跳系统设置（既定口径：需要时
/// 才引导、同次使用不反复弹窗打扰）。
library;

import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/public_folder.dart';

/// 种子目录相对手机根目录的路径（用户指定）。
const mytvTorrentDirRelative = 'MYTV/种子';

/// 种子目录扫描结果：目录状态 + 待处理文件 + 已处理跳过数。
class TorrentDirScan {
  const TorrentDirScan({
    required this.directoryPath,
    required this.directoryExists,
    required this.hasAccess,
    required this.files,
    required this.skippedProcessed,
  });

  final String directoryPath;

  /// 目录存在（或已顺手建好）。没权限时可能判不准，按
  /// [hasAccess] 一起看。
  final bool directoryExists;

  /// 有全部文件访问权限（能直读根目录任意文件夹）。
  final bool hasAccess;

  /// 本轮要处理的新/变过的种子文件（已处理过的已剔掉）。
  final List<TorrentScanFile> files;

  /// 目录里已处理过、本轮跳过的种子数。
  final int skippedProcessed;
}

/// 扫描到的一个种子文件：显示名 + 字节 + 文件签名
/// （路径|大小|修改时间，文件变了签名就变、重新处理）。
class TorrentScanFile {
  const TorrentScanFile({
    required this.name,
    required this.bytes,
    required this.signature,
  });

  final String name;
  final List<int> bytes;
  final String signature;
}

/// 已处理种子文件签名表（SharedPreferences 字符串表，上限
/// 2000 条丢最旧）：提交成功/已离线过跳过/解析失败都记
/// （解析失败的文件不变就不再重复报错）；提交失败（网络等）
/// 不记，下次进页自动重试。读不到/记不上静默当空表。
class ProcessedTorrentFiles {
  ProcessedTorrentFiles._();

  static const prefsKey = 'offline_torrent_scan_processed_files';
  static const _cap = 2000;

  static Future<Set<String>> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(prefsKey) ?? const <String>[]).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> add(String signature) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getStringList(prefsKey) ?? <String>[];
      if (current.contains(signature)) return;
      final next = [...current, signature];
      if (next.length > _cap) next.removeRange(0, next.length - _cap);
      await prefs.setStringList(prefsKey, next);
    } catch (_) {}
  }
}

/// 扫种子目录：列 .torrent（不分大小写、只扫一层），剔掉
/// 已处理签名，剩下的读字节回给页面逐个解析提交。读单个
/// 文件失败不整轮崩：该文件按空字节回，页面解析时如实
/// 报错「种子文件是空的」并记已处理。
Future<TorrentDirScan> scanMytvTorrentDirectory() async {
  final root = await PublicFolder.publicRoot();
  final dir = Directory('$root/$mytvTorrentDirRelative');
  final hasAccess = await PublicFolder.hasAllFilesAccess();
  var exists = false;
  try {
    exists = await dir.exists();
    if (!exists && hasAccess) {
      await dir.create(recursive: true);
      exists = true;
    }
  } catch (_) {
    exists = false;
  }
  if (!exists) {
    return TorrentDirScan(
      directoryPath: dir.path,
      directoryExists: false,
      hasAccess: hasAccess,
      files: const [],
      skippedProcessed: 0,
    );
  }
  final processed = await ProcessedTorrentFiles.read();
  final files = <TorrentScanFile>[];
  var skipped = 0;
  try {
    final entities = await dir.list().toList();
    entities.sort((a, b) => a.path.compareTo(b.path));
    for (final entity in entities) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.toLowerCase().endsWith('.torrent')) continue;
      int size;
      int modifiedMs;
      try {
        final stat = await entity.stat();
        size = stat.size;
        modifiedMs = stat.modified.millisecondsSinceEpoch;
      } catch (_) {
        size = -1;
        modifiedMs = -1;
      }
      final signature = '${entity.path}|$size|$modifiedMs';
      if (processed.contains(signature)) {
        skipped++;
        continue;
      }
      List<int> bytes;
      try {
        bytes = await entity.readAsBytes();
      } catch (_) {
        bytes = const [];
      }
      files.add(
        TorrentScanFile(name: name, bytes: bytes, signature: signature),
      );
    }
  } catch (_) {
    // 列目录被系统拒（没全部文件权限）：如实按没权限回，
    // 页面提示引导，不假装扫过。
    return TorrentDirScan(
      directoryPath: dir.path,
      directoryExists: true,
      hasAccess: false,
      files: const [],
      skippedProcessed: 0,
    );
  }
  return TorrentDirScan(
    directoryPath: dir.path,
    directoryExists: true,
    hasAccess: hasAccess,
    files: files,
    skippedProcessed: skipped,
  );
}
