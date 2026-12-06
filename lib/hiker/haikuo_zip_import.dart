import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'hiker_sites.dart';

/// 海阔备份压缩包（.zip）导入的共享接缝（大文件口径）。
///
/// 原版海阔的站点备份是一份 zip（用户手里的 hikerV8.83.zip 有
/// 162MB）：里面装着规则库 .db（可能还套一层内嵌 zip，如
/// script-rule.zip 式）、散装规则 JSON 与口令文本。老路只有
/// [HaikuoStore.importBytes] 的内存版 zip 分流——整包字节先进
/// 内存、再整包解压，百 MB 量级必爆。本接缝按路径接管：
///
/// - 不是 zip（文件头不是 PK）→ 返回 null，调用方照旧走原链；
/// - 是 zip → 后台 isolate 里只读中央目录（不全量解压）先过
///   安全闸（条目数/单条目/总量上限、解压炸弹压缩比拦截），
///   再把规则库条目与散件条目**流式解压落盘**并逐条目验大小
///   与 CRC32，主 isolate 只做探库与登记；
/// - 路由：规则库先行整库直迁（[HaikuoStore.importDbFile] 按
///   路径读行），散件后走 [HaikuoStore.importBytes] 既有规则
///   导入，最后汇总一份中文结果；
/// - 全程异常收口：任何未预料的异常都转中文实因返回，不抛、
///   不闪退、不漏英文原文（界面不许露英文异常的既有口径）。
///
/// [store] 仅测试注入用，默认全 App 共用仓库。

/// zip 文件头魔数：PK\x03\x04（普通）、PK\x05\x06（空包）、
/// PK\x07\x08（分卷）。只认这三样，其余不抢。
bool isZipBytes(List<int> bytes) {
  return bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07);
}

/// 安全闸（常量钉死，单测按此口径造夹具）：
/// 条目总数上限——正常备份包是几十到几百个条目，万级是异常包。
const int kHikerZipMaxEntries = 5000;

/// 单条目解压后大小上限（1GiB）：规则库本体再大也远不到这，
/// 到这量级的是视频/图片等非规则内容或异常包。
const int kHikerZipMaxEntryBytes = 1 << 30;

/// 全包解压总量上限（2GiB）。
const int kHikerZipMaxTotalBytes = 2 << 30;

/// 解压炸弹红线：解压后 ≥16MiB 的条目，压缩比（解压/压缩）
/// 超过 100 倍按炸弹拦下。正常规则库/JSON 的压缩比在个位数，
/// 不会误伤；纯零填充这类高压缩比巨型条目正是要拦的形态。
const int kHikerZipBombRatio = 100;
const int kHikerZipBombMinBytes = 16 << 20;

/// 散件规则文件读进内存的上限（16MiB）：JSON/口令文本远小于
/// 此，超过的按「太大了」跳过并在汇总里点名，不整份读入。
const int kHikerZipMaxLooseBytes = 16 << 20;

/// 一次 zip 导入的结果（富版）：批量导入链要站名清单做汇总，
/// 页面漏斗只用 ok/message/siteIds（见 [tryImportHikerZipFile]）。
class HikerZipImportOutcome {
  const HikerZipImportOutcome({
    required this.ok,
    required this.message,
    this.siteIds = const [],
    this.programs = const [],
    this.replacedNames = const [],
    this.problems = const [],
  });

  final bool ok;
  final String message;
  final List<String> siteIds;

  /// 本次实际导入的规则（新增＋更新）。
  final List<HaikuoProgram> programs;

  /// 本次被同名原位替换掉的规则名。
  final List<String> replacedNames;

  /// 导入过程中跳过/失败的条目说明（中文，已含在 [message] 里；
  /// 单独一份给按条目汇总的呈现层用）。
  final List<String> problems;
}

/// zip 导入主入口：不是 zip 返回 null；是 zip 必回结果
/// （成功或中文失败实因），不抛异常。
Future<HikerZipImportOutcome?> importHikerZipFile({
  required String path,
  required String sourceName,
  HaikuoStore? store,
}) async {
  // 先探 4 字节文件头：读不到或不是 PK 就不抢，让原链照旧。
  try {
    final raf = await File(path).open();
    try {
      if (!isZipBytes(await raf.read(4))) return null;
    } finally {
      await raf.close();
    }
  } catch (_) {
    return null;
  }
  final target = store ?? haikuoStore;
  Directory? workDir;
  try {
    workDir = await Directory.systemTemp.createTemp('haikuo_zip_import_');
    final manifest = await Isolate.run(
      () => _extractHikerZipEntries(
        zipPath: path,
        workDirPath: workDir!.path,
      ),
    );
    final fatal = manifest['error'] as String?;
    if (fatal != null) {
      return HikerZipImportOutcome(
        ok: false,
        message: '「$sourceName」$fatal',
      );
    }
    return await _routeExtractedEntries(
      manifest,
      sourceName: sourceName,
      store: target,
    );
  } on HaikuoFormatException catch (e) {
    return HikerZipImportOutcome(ok: false, message: e.message);
  } catch (_) {
    return HikerZipImportOutcome(
      ok: false,
      message: '「$sourceName」导入失败：压缩包读取异常，文件可能已损坏',
    );
  } finally {
    if (workDir != null) {
      try {
        await workDir.delete(recursive: true);
      } catch (_) {
        // 临时目录删不掉无妨，系统会回收
      }
    }
  }
}

/// 字节版入口（文件选择器只给字节的链用）：字节先落临时
/// 文件再走路径路——解压与校验仍是流式的，不整包解压进
/// 内存。不是 zip 返回 null。
Future<HikerZipImportOutcome?> importHikerZipBytes(
  List<int> bytes, {
  required String sourceName,
  HaikuoStore? store,
}) async {
  if (!isZipBytes(bytes)) return null;
  final tmp = File(
    p.join(
      Directory.systemTemp.path,
      'haikuo_zip_bytes_${DateTime.now().microsecondsSinceEpoch}.zip',
    ),
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    return await importHikerZipFile(
      path: tmp.path,
      sourceName: sourceName,
      store: store,
    );
  } finally {
    try {
      await tmp.delete();
    } catch (_) {
      // 临时文件删不掉无妨，系统会回收
    }
  }
}

/// [importHikerZipFile] 的漏斗版（与整库直迁接缝同形状）：
/// 外部打开/数据库管理页/站源管理页三处先行拦截用。
Future<({bool ok, String message, List<String> siteIds})?>
tryImportHikerZipFile({
  required String path,
  required String sourceName,
  HaikuoStore? store,
}) async {
  final outcome = await importHikerZipFile(
    path: path,
    sourceName: sourceName,
    store: store,
  );
  if (outcome == null) return null;
  return (
    ok: outcome.ok,
    message: outcome.message,
    siteIds: outcome.siteIds,
  );
}

/// 解出的条目按「先库后散件」落账并汇总成一份中文结果。
Future<HikerZipImportOutcome> _routeExtractedEntries(
  Map<String, Object?> manifest, {
  required String sourceName,
  required HaikuoStore store,
}) async {
  final dbs = (manifest['dbs'] as List).cast<Map<String, Object?>>();
  final loose = (manifest['loose'] as List).cast<Map<String, Object?>>();
  final problems = <String>[
    ...(manifest['failed'] as List).cast<String>(),
    ...(manifest['notes'] as List).cast<String>(),
  ];
  final programs = <HaikuoProgram>[];
  final replacedNames = <String>[];
  final lines = <String>[];

  void collect(HaikuoImportResult result, String what) {
    final got = [...result.added, ...result.updated];
    if (got.isEmpty) {
      problems.add('$what 里没有可导入的规则');
      return;
    }
    programs.addAll(got);
    lines.add('$what 导入 ${got.length} 个规则');
    replacedNames.addAll(result.replacedNames);
    if (result.replacedNames.isNotEmpty) {
      lines.add('已替换同名规则 ${result.replacedNames.join('、')}');
    }
    problems.addAll(result.notes);
  }

  // 先库：逐个探表，是海阔库才直迁；不是的点名跳过（不抢
  // 女优库等别人的库——但它出现在海阔备份包里，多半是装错了
  // 包，汇总里说清比静默吞掉强）。
  for (final db in dbs) {
    final dbPath = db['path'] as String;
    final dbName = db['name'] as String;
    if (!await store.isHikerRuleDatabasePath(dbPath)) {
      problems.add('数据库「$dbName」不是海阔规则库，已跳过');
      continue;
    }
    try {
      final result = await store.importDbFile(
        dbPath,
        origin: '压缩包：$sourceName',
      );
      collect(result, '数据库「$dbName」');
    } on HaikuoFormatException catch (e) {
      problems.add('数据库「$dbName」导入失败：${e.message}');
    } catch (_) {
      problems.add('数据库「$dbName」导入失败：数据库读取异常');
    }
  }
  // 后散件：JSON/口令文本走仓库既有规则导入（与文件导入同落点）。
  for (final item in loose) {
    final itemPath = item['path'] as String;
    final itemName = item['name'] as String;
    final file = File(itemPath);
    final length = await file.length();
    if (length > kHikerZipMaxLooseBytes) {
      problems.add('规则文件「$itemName」太大（超过 16MB），未导入');
      continue;
    }
    try {
      final result = await store.importBytes(
        await file.readAsBytes(),
        origin: '压缩包条目：$itemName',
      );
      collect(result, '规则文件「$itemName」');
    } on HaikuoFormatException catch (e) {
      problems.add('规则文件「$itemName」导入失败：${e.message}');
    } catch (_) {
      problems.add('规则文件「$itemName」导入失败');
    }
  }

  if (programs.isEmpty) {
    return HikerZipImportOutcome(
      ok: false,
      message:
          '「$sourceName」里没有可导入的海阔规则：'
          '${_describeZipContents(manifest)}'
          '${problems.isEmpty ? '' : '；${problems.join('；')}'}',
      problems: problems,
    );
  }
  return HikerZipImportOutcome(
    ok: true,
    message:
        '已从压缩包导入 ${programs.length} 个规则：${lines.join('；')}'
        '${problems.isEmpty ? '' : '；${problems.join('；')}'}',
    siteIds: [for (final program in programs) hikerSiteIdOf(program)],
    programs: programs,
    replacedNames: replacedNames,
    problems: problems,
  );
}

/// 没导成时点名包里到底有什么：总文件数、库几个、散件几个、
/// 其余文件的示例名——不许用一句「无法识别」打发。
String _describeZipContents(Map<String, Object?> manifest) {
  final total = manifest['totalFiles'] as int? ?? 0;
  if (total == 0) return '压缩包是空的，没有任何文件';
  final dbCount = manifest['dbCount'] as int? ?? 0;
  final looseCount = manifest['looseCount'] as int? ?? 0;
  final otherCount = manifest['otherCount'] as int? ?? 0;
  final samples = (manifest['otherSamples'] as List?)?.cast<String>() ?? [];
  final parts = <String>[
    '共 $total 个文件',
    if (dbCount > 0) '数据库 $dbCount 个',
    if (looseCount > 0) '规则文件 $looseCount 个',
    if (otherCount > 0)
      '其余 $otherCount 个不是规则内容'
      '${samples.isEmpty ? '' : '（如 ${samples.join('、')}）'}',
  ];
  return parts.join('，');
}

/// 扫描＋解压（后台 isolate 里跑，纯本地 IO、无插件通道）：
/// 读中央目录过安全闸 → 规则库/散件条目流式解压落盘 → 逐条
/// 验大小与 CRC32。内嵌 zip 只展开一层（script-rule.zip 式），
/// 更深的点名不展开。返回的清单全是可跨 isolate 传的基本类型。
Future<Map<String, Object?>> _extractHikerZipEntries({
  required String zipPath,
  required String workDirPath,
}) async {
  final dbs = <Map<String, Object?>>[];
  final loose = <Map<String, Object?>>[];
  final failed = <String>[];
  final notes = <String>[];
  final otherSamples = <String>[];
  var totalFiles = 0;
  var dbCount = 0;
  var looseCount = 0;
  var otherCount = 0;
  var totalUncompressed = 0;
  var serial = 0;

  String? fatal;
  try {
    await _scanZipInto(
      zipPath: zipPath,
      displayPrefix: '',
      depth: 0,
      workDirPath: workDirPath,
      nextSerial: () => serial++,
      registerEntryBytes: (size) {
        totalUncompressed += size;
        if (totalUncompressed > kHikerZipMaxTotalBytes) {
          throw const _ZipGuardException('解压后的总大小超过 2GB 上限，不像正常的备份包，已停止导入');
        }
      },
      onFile: (kind, extractedPath, displayName) {
        totalFiles++;
        switch (kind) {
          case _EntryKind.db:
            dbCount++;
            dbs.add({'path': extractedPath, 'name': displayName});
          case _EntryKind.loose:
            looseCount++;
            loose.add({'path': extractedPath, 'name': displayName});
          case _EntryKind.other:
            otherCount++;
            if (otherSamples.length < 5) otherSamples.add(displayName);
        }
      },
      onFailed: (displayName, reason) {
        totalFiles++;
        failed.add('「$displayName」$reason');
      },
      onNote: notes.add,
    );
  } on _ZipGuardException catch (e) {
    fatal = e.message;
  } catch (_) {
    fatal = '压缩包已损坏，读不出文件目录';
  }
  return {
    'error': fatal,
    'dbs': dbs,
    'loose': loose,
    'failed': failed,
    'notes': notes,
    'totalFiles': totalFiles,
    'dbCount': dbCount,
    'looseCount': looseCount,
    'otherCount': otherCount,
    'otherSamples': otherSamples,
  };
}

enum _EntryKind { db, loose, other }

class _ZipGuardException implements Exception {
  const _ZipGuardException(this.message);
  final String message;
}

/// 扫一层 zip：目录闸 → 分类 → 需要的条目流式解压＋校验 →
/// 回调登记。内嵌 zip 以临时文件形式递归一层。
Future<void> _scanZipInto({
  required String zipPath,
  required String displayPrefix,
  required int depth,
  required String workDirPath,
  required int Function() nextSerial,
  required void Function(int size) registerEntryBytes,
  required void Function(_EntryKind kind, String path, String displayName)
  onFile,
  required void Function(String displayName, String reason) onFailed,
  required void Function(String note) onNote,
}) async {
  final input = InputFileStream(zipPath);
  try {
    final directory = ZipDirectory()..read(input);
    final headers = directory.fileHeaders;
    // archive 对截断包不抛错、只给空目录：目录为空时验一遍
    // 尾部的中央目录结束标记（EOCD）还在不在——不在就是包
    // 被截断/损坏，不能误报成「空包」。
    if (headers.isEmpty && !await _zipHasEocd(zipPath)) {
      throw const _ZipGuardException('压缩包已损坏，读不出文件目录');
    }
    if (headers.length > kHikerZipMaxEntries) {
      throw const _ZipGuardException('文件太多（超过 5000 个），不像正常的备份包，已停止导入');
    }
    // 安全闸先行：整层目录看完再解压任何一个条目。
    for (final header in headers) {
      if (header.filename.endsWith('/')) continue;
      final size = header.uncompressedSize;
      if (size > kHikerZipMaxEntryBytes) {
        throw _ZipGuardException(
          '条目「${header.filename}」解压后超过 1GB 上限，不像规则内容，已停止导入',
        );
      }
      if (size >= kHikerZipBombMinBytes) {
        final compressed = header.compressedSize;
        if (compressed <= 0 || size / compressed > kHikerZipBombRatio) {
          throw _ZipGuardException(
            '条目「${header.filename}」压缩比例异常（解压后 ${_sizeText(size)}、'
            '压缩包里只占 ${_sizeText(compressed)}），疑似异常压缩包，已停止导入',
          );
        }
      }
      registerEntryBytes(size);
    }
    final archive = ZipDecoder().decodeStream(input);
    final byName = <String, ArchiveFile>{};
    for (final file in archive.files) {
      byName.putIfAbsent(file.name, () => file);
    }
    for (final header in headers) {
      final name = header.filename;
      if (name.endsWith('/')) continue;
      final displayName = displayPrefix.isEmpty ? name : '$displayPrefix/$name';
      final lower = name.toLowerCase();
      final isDb =
          lower.endsWith('.db') ||
          lower.endsWith('.sqlite') ||
          lower.endsWith('.sqlite3');
      final isLoose = lower.endsWith('.json') || lower.endsWith('.txt');
      final isInnerZip = lower.endsWith('.zip');
      if (!isDb && !isLoose && !isInnerZip) {
        onFile(_EntryKind.other, '', displayName);
        continue;
      }
      if (isInnerZip && depth >= 1) {
        onNote('「$displayName」是更深一层嵌套的压缩包，未再展开');
        onFile(_EntryKind.other, '', displayName);
        continue;
      }
      // 加密条目解不了：点名跳过，不让整包陪葬。
      if (header.generalPurposeBitFlag & 0x1 != 0) {
        onFailed(displayName, '是加密条目，无法读取');
        continue;
      }
      final entry = byName[name];
      if (entry == null) {
        onFailed(displayName, '在压缩包里读不到内容');
        continue;
      }
      final ext = isDb
          ? '.db'
          : isInnerZip
          ? '.zip'
          : (lower.endsWith('.txt') ? '.txt' : '.json');
      final outPath = p.join(
        workDirPath,
        'entry_${nextSerial()}$ext',
      );
      final written = await _extractEntry(entry, header, outPath);
      if (written != null) {
        onFailed(displayName, written);
        continue;
      }
      if (isInnerZip) {
        // 内嵌包这一层出问题（损坏/触发安全闸）只算这个条目
        // 失败，不带崩外层其余条目；安全闸拦下的条目本就不会
        // 被解压，降级成失败说明不减防护。
        try {
          await _scanZipInto(
            zipPath: outPath,
            displayPrefix: displayName,
            depth: depth + 1,
            workDirPath: workDirPath,
            nextSerial: nextSerial,
            registerEntryBytes: registerEntryBytes,
            onFile: onFile,
            onFailed: onFailed,
            onNote: onNote,
          );
        } on _ZipGuardException catch (e) {
          onFailed(displayName, e.message);
        } catch (_) {
          onFailed(displayName, '内嵌压缩包已损坏，读不出文件目录');
        }
        try {
          await File(outPath).delete();
        } catch (_) {}
      } else {
        onFile(isDb ? _EntryKind.db : _EntryKind.loose, outPath, displayName);
      }
    }
  } finally {
    await input.close();
  }
}

/// 流式解压单个条目落盘并校验：大小对不上或 CRC32 对不上
/// 都按条目损坏处理（返回中文实因），不抛、不带崩整包。
Future<String?> _extractEntry(
  ArchiveFile entry,
  ZipFileHeader header,
  String outPath,
) async {
  final outFile = File(outPath);
  final output = OutputFileStream(outPath);
  try {
    entry.writeContent(output);
  } catch (_) {
    try {
      await output.close();
    } catch (_) {}
    try {
      await outFile.delete();
    } catch (_) {}
    return '解压失败，条目可能已损坏';
  }
  await output.close();
  try {
    final actual = await outFile.length();
    if (actual != header.uncompressedSize) {
      await outFile.delete();
      return '解压不完整，条目可能已损坏';
    }
    if (header.crc32 != 0) {
      var crc = 0;
      await for (final chunk in outFile.openRead()) {
        crc = getCrc32(chunk, crc);
      }
      if (crc != header.crc32) {
        await outFile.delete();
        return '校验失败，条目已损坏';
      }
    }
  } catch (_) {
    try {
      await outFile.delete();
    } catch (_) {}
    return '解压后校验失败，条目可能已损坏';
  }
  return null;
}

/// zip 尾部有没有中央目录结束标记（EOCD, PK\x05\x06）：
/// 只读最后一段（注释最长 64KB＋记录 22 字节），不整份读。
Future<bool> _zipHasEocd(String path) async {
  final raf = await File(path).open();
  try {
    final length = await raf.length();
    const window = 65557;
    final start = length > window ? length - window : 0;
    await raf.setPosition(start);
    final tail = await raf.read(length - start);
    for (var i = tail.length - 4; i >= 0; i--) {
      if (tail[i] == 0x50 &&
          tail[i + 1] == 0x4B &&
          tail[i + 2] == 0x05 &&
          tail[i + 3] == 0x06) {
        return true;
      }
    }
    return false;
  } finally {
    await raf.close();
  }
}

String _sizeText(int bytes) {
  if (bytes >= 1 << 30) {
    return '${(bytes / (1 << 30)).toStringAsFixed(1)}GB';
  }
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)}MB';
  if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(1)}KB';
  return '$bytes 字节';
}
