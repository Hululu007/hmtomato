import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'haikuo_codec.dart';
import 'haikuo_helpers.dart';
import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'hiker_sites.dart';

/// 海阔备份包（hiker_54.db + rules.zip + data.zip）的导入器。
///
/// 原来这条路是把整个文件读成字节、再用 zip 库一次性解开——备份包
/// 动辄 160 MB，光这两步就把手机内存吃穿，导入直接闪退。
///
/// 这里的做法：
/// - 只看文件头判型，不整包读；
/// - zip 走「读中央目录 → 只把需要的那一个条目流式解到临时文件」，
///   其余条目（几十 MB 的 data.zip / rules.zip）一个字节都不碰；
/// - 规则数据库用 sqflite 只读打开、按页读，一页解析完就压成
///   压缩态条目，正文不再留在内存里；
/// - 最后把整库以流式写回 programs.json，不拼一个上百 MB 的大字符串。
/// 用户在进度窗上按了取消。已经写进库的条目保留（不半途回滚）。
class HaikuoImportCancelled implements Exception {
  const HaikuoImportCancelled();
}

class HaikuoBackupImporter {
  HaikuoBackupImporter({HaikuoStore? store}) : store = store ?? haikuoStore;

  final HaikuoStore store;

  static const _pageSize = 200;

  /// 进度回调：stage 是给人看的一句话，done/total 是条目数
  /// （total 未知时 <= 0）。
  Future<HaikuoImportResult> importPath(
    String path, {
    String origin = '备份文件',
    void Function(String stage, int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const HaikuoFormatException('文件不在了，请重新选一次');
    }
    final head = await _readHead(file, 32);
    if (head.isEmpty) {
      throw const HaikuoFormatException('这个文件是空的');
    }
    if (isSqliteBytes(head)) {
      return _importDbFile(
        file,
        origin: origin,
        onProgress: onProgress,
        cancelled: cancelled,
      );
    }
    if (head.length >= 4 &&
        head[0] == 0x50 &&
        head[1] == 0x4b &&
        (head[2] == 3 || head[2] == 5)) {
      return _importZipFile(
        file,
        origin: origin,
        onProgress: onProgress,
        cancelled: cancelled,
      );
    }
    final size = await file.length();
    if (size > 24 * 1024 * 1024) {
      throw const HaikuoFormatException(
        '这个文件既不是规则 JSON、也不是海阔备份库，太大了读不动',
      );
    }
    onProgress?.call('正在解析规则文本', 0, 0);
    final bytes = await file.readAsBytes();
    return store.importBytes(bytes, origin: origin);
  }

  Future<HaikuoImportResult> _importZipFile(
    File file, {
    required String origin,
    void Function(String stage, int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    onProgress?.call('正在读备份包目录', 0, 0);
    final entries = await HikerZipIndex.read(file);
    if (entries.isEmpty) {
      throw const HaikuoFormatException('压缩包读不出来，可能不是标准 zip');
    }

    // 备份包里的 .db 不止一个，先挑海阔自己的规则库。
    int rank(String name) {
      final lower = name.toLowerCase();
      if (lower.contains('hiker')) return 0;
      if (lower.contains('rule')) return 1;
      return 2;
    }

    final dbs = entries
        .where((e) => e.name.toLowerCase().endsWith('.db'))
        .toList()
      ..sort((a, b) => rank(a.name).compareTo(rank(b.name)));

    final tempRoot = await getTemporaryDirectory();
    final tempDir = Directory(p.join(tempRoot.path, 'hiker_import'));
    if (!await tempDir.exists()) await tempDir.create(recursive: true);

    final notes = <String>[];
    final collected = <Map<String, dynamic>>[];
    final replacedNames = <String>[];
    var imported = 0;

    try {
      for (final entry in dbs) {
        if (cancelled?.call() == true) throw const HaikuoImportCancelled();
        if (entry.uncompressedSize > 400 * 1024 * 1024) {
          notes.add(
            '${entry.name} 太大（${_sizeText(entry.uncompressedSize)}），已跳过',
          );
          continue;
        }
        final tmpPath = p.join(
          tempDir.path,
          'hiker_${DateTime.now().microsecondsSinceEpoch}.db',
        );
        onProgress?.call('正在从备份包里解出 ${p.basename(entry.name)}', 0, 0);
        await HikerZipIndex.extractTo(file, entry, tmpPath);
        try {
          imported += await _collectDbRows(
            File(tmpPath),
            origin: origin,
            onProgress: onProgress,
            collected: collected,
            replacedNames: replacedNames,
            cancelled: cancelled,
          );
        } on HaikuoFormatException catch (error) {
          notes.add('${entry.name}：${error.message}');
        } finally {
          try {
            final tmp = File(tmpPath);
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {
            // 临时文件删不掉不影响结果，下次导入前会清目录
          }
        }
      }

      // 包里散放的规则 JSON（只读小文件，几十 MB 的 data.zip 不碰）。
      for (final entry in entries) {
        final lower = entry.name.toLowerCase();
        if (!(lower.endsWith('.json') || lower.endsWith('.txt'))) continue;
        if (entry.uncompressedSize > 4 * 1024 * 1024) continue;
        try {
          final bytes = await HikerZipIndex.readEntry(file, entry);
          final programs = HaikuoCodec.parseBytes(
            bytes,
            origin: origin,
            dropped: notes,
          );
          for (final program in programs) {
            collected.add(program.toJson());
          }
          imported += programs.length;
        } catch (_) {
          // 单个 JSON 不合规矩不影响整包导入
        }
      }
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {
        // 同上
      }
    }

    if (collected.isEmpty) {
      throw HaikuoFormatException(
        notes.isEmpty ? '备份包里没有找到规则' : notes.first,
      );
    }
    onProgress?.call('正在写入规则库', imported, imported);
    final merged = await store.mergeJsonEntries(collected);
    return HaikuoImportResult(
      added: const [],
      updated: const [],
      notes: notes,
      replacedNames: replacedNames,
      importedCount: merged,
    );
  }

  Future<HaikuoImportResult> _importDbFile(
    File file, {
    required String origin,
    void Function(String stage, int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final collected = <Map<String, dynamic>>[];
    final replacedNames = <String>[];
    final count = await _collectDbRows(
      file,
      origin: origin,
      onProgress: onProgress,
      collected: collected,
      replacedNames: replacedNames,
      cancelled: cancelled,
    );
    if (collected.isEmpty) {
      throw const HaikuoFormatException('数据库里没有可导入的规则');
    }
    onProgress?.call('正在写入规则库', count, count);
    final merged = await store.mergeJsonEntries(collected);
    return HaikuoImportResult(
      added: const [],
      updated: const [],
      replacedNames: replacedNames,
      importedCount: merged,
    );
  }

  /// 分页读规则表，逐页压成条目塞进 [collected]（不保留正文原文）。
  Future<int> _collectDbRows(
    File dbFile, {
    required String origin,
    required List<Map<String, dynamic>> collected,
    required List<String> replacedNames,
    void Function(String stage, int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    Database? db;
    try {
      db = await openDatabase(dbFile.path, readOnly: true);
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='articlelistrule'",
      );
      if (tables.isEmpty) {
        throw const HaikuoFormatException('数据库里没有找到规则表 articlelistrule');
      }
      final totalRow = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM articlelistrule',
      );
      final total = totalRow.isEmpty
          ? 0
          : (totalRow.first['c'] as int? ?? 0);
      onProgress?.call('正在读规则表', 0, total);
      var offset = 0;
      var imported = 0;
      while (offset < total) {
        if (cancelled?.call() == true) throw const HaikuoImportCancelled();
        final rows = await db.rawQuery(
          'SELECT * FROM articlelistrule LIMIT ? OFFSET ?',
          [_pageSize, offset],
        );
        if (rows.isEmpty) break;
        final rules = <Map<String, dynamic>>[];
        for (final row in rows) {
          final rule = haikuoDbRowToRule({
            for (final e in row.entries) e.key: e.value,
          });
          if (rule == null) continue;
          rules.add(rule);
        }
        if (rules.isNotEmpty) {
          try {
            final programs = HaikuoCodec.parseDecoded(rules, origin: origin);
            for (final program in programs) {
              collected.add(program.toJson());
            }
            imported += programs.length;
          } catch (_) {
            // 单页里某条规则畸形不挡整表
          }
        }
        offset += rows.length;
        onProgress?.call('正在解析规则', offset, total);
      }
      return imported;
    } finally {
      await db?.close();
    }
  }

  static Future<Uint8List> _readHead(File file, int length) async {
    final raf = await file.open();
    try {
      final size = await raf.length();
      final want = size < length ? size : length;
      final bytes = await raf.read(want);
      return Uint8List.fromList(bytes);
    } finally {
      await raf.close();
    }
  }

  static String _sizeText(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(0)}MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)}KB';
  }
}

/// zip 中央目录里的一个条目。
class HikerZipEntry {
  const HikerZipEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String name;
  final int method;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

/// 只读的 zip 索引导航：读中央目录拿条目表，按条目流式解压，
/// 全程不让整个压缩包进内存。
class HikerZipIndex {
  static const _cenSig = 0x02014b50;

  static Future<List<HikerZipEntry>> read(File file) async {
    final raf = await file.open();
    try {
      final length = await raf.length();
      if (length < 22) return const [];
      final tailLen = length < 70000 ? length : 70000;
      await raf.setPosition(length - tailLen);
      final tail = Uint8List.fromList(await raf.read(tailLen));
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tail[i] == 0x50 &&
            tail[i + 1] == 0x4b &&
            tail[i + 2] == 5 &&
            tail[i + 3] == 6) {
          eocd = i;
          break;
        }
      }
      if (eocd < 0) return const [];
      final data = ByteData.sublistView(tail);
      final count = data.getUint16(eocd + 10, Endian.little);
      final cdSize = data.getUint32(eocd + 12, Endian.little);
      final cdOffset = data.getUint32(eocd + 16, Endian.little);
      if (cdSize == 0 || cdSize > 64 * 1024 * 1024) return const [];
      await raf.setPosition(cdOffset);
      final cd = Uint8List.fromList(await raf.read(cdSize));
      final cdData = ByteData.sublistView(cd);
      final out = <HikerZipEntry>[];
      var pos = 0;
      while (pos + 46 <= cd.length && out.length <= count + 1) {
        if (cdData.getUint32(pos, Endian.little) != _cenSig) break;
        final method = cdData.getUint16(pos + 10, Endian.little);
        var compSize = cdData.getUint32(pos + 20, Endian.little);
        var uncompSize = cdData.getUint32(pos + 24, Endian.little);
        final nameLen = cdData.getUint16(pos + 28, Endian.little);
        final extraLen = cdData.getUint16(pos + 30, Endian.little);
        final commentLen = cdData.getUint16(pos + 32, Endian.little);
        var localOffset = cdData.getUint32(pos + 42, Endian.little);
        final name = utf8.decode(
          cd.sublist(pos + 46, pos + 46 + nameLen),
          allowMalformed: true,
        );
        // ZIP64 扩展字段：真正的尺寸/偏移在 extra 的 0x0001 段里。
        if (compSize == 0xFFFFFFFF ||
            uncompSize == 0xFFFFFFFF ||
            localOffset == 0xFFFFFFFF) {
          var epos = pos + 46 + nameLen;
          final eend = epos + extraLen;
          while (epos + 4 <= eend) {
            final id = cdData.getUint16(epos, Endian.little);
            final size = cdData.getUint16(epos + 2, Endian.little);
            if (id == 0x0001) {
              var q = epos + 4;
              if (uncompSize == 0xFFFFFFFF && q + 8 <= eend) {
                uncompSize = cdData.getUint64(q, Endian.little);
                q += 8;
              }
              if (compSize == 0xFFFFFFFF && q + 8 <= eend) {
                compSize = cdData.getUint64(q, Endian.little);
                q += 8;
              }
              if (localOffset == 0xFFFFFFFF && q + 8 <= eend) {
                localOffset = cdData.getUint64(q, Endian.little);
              }
              break;
            }
            epos += 4 + size;
          }
        }
        out.add(
          HikerZipEntry(
            name: name,
            method: method,
            compressedSize: compSize,
            uncompressedSize: uncompSize,
            localHeaderOffset: localOffset,
          ),
        );
        pos += 46 + nameLen + extraLen + commentLen;
      }
      return out;
    } finally {
      await raf.close();
    }
  }

  /// 把 [entry] 解到 [targetPath]：按 512KB 分块解压、边解边写盘。
  static Future<void> extractTo(
    File file,
    HikerZipEntry entry,
    String targetPath,
  ) async {
    final raf = await file.open();
    final out = File(targetPath).openWrite();
    try {
      await raf.setPosition(entry.localHeaderOffset + 26);
      final headerBytes = await raf.read(4);
      final header = ByteData.sublistView(
        Uint8List.fromList(headerBytes),
      );
      final nameLen = header.getUint16(0, Endian.little);
      final extraLen = header.getUint16(2, Endian.little);
      final dataStart = entry.localHeaderOffset + 30 + nameLen + extraLen;
      await raf.setPosition(dataStart);

      const chunk = 512 * 1024;
      var remaining = entry.compressedSize;
      if (entry.method == 0) {
        while (remaining > 0) {
          final want = remaining < chunk ? remaining : chunk;
          out.add(await raf.read(want));
          remaining -= want;
        }
      } else {
        final filter = RawZLibFilter.inflateFilter(raw: true);
        while (remaining > 0) {
          final want = remaining < chunk ? remaining : chunk;
          final input = await raf.read(want);
          if (input.isEmpty) break;
          remaining -= input.length;
          filter.process(input, 0, input.length);
          // 必须把这一块的产出抽干才能喂下一块，否则 zlib 会报
          // 「Call to Process while still processing data」。
          while (true) {
            final produced = filter.processed(flush: false);
            if (produced == null || produced.isEmpty) break;
            out.add(produced);
          }
        }
        while (true) {
          final tail = filter.processed(flush: true, end: true);
          if (tail == null || tail.isEmpty) break;
          out.add(tail);
        }
      }
      await out.flush();
    } finally {
      await out.close();
      await raf.close();
    }
  }

  static Future<Uint8List> readEntry(File file, HikerZipEntry entry) async {
    final dir = await getTemporaryDirectory();
    final tmp = p.join(
      dir.path,
      'hiker_entry_${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await extractTo(file, entry, tmp);
      return await File(tmp).readAsBytes();
    } finally {
      try {
        await File(tmp).delete();
      } catch (_) {
        // 忽略
      }
    }
  }
}
