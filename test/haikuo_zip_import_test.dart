import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/haikuo_zip_import.dart';
import 'package:fqapp/services/external_file_intake.dart';
import 'package:fqapp/services/local_file_import.dart';


typedef _OpenNative = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _OpenDart = int Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CloseNative = Int32 Function(Pointer<Void>);
typedef _CloseDart = int Function(Pointer<Void>);
typedef _PrepareNative = Int32 Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Int32,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Utf8>>,
);
typedef _PrepareDart = int Function(
  Pointer<Void>,
  Pointer<Utf8>,
  int,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Utf8>>,
);
typedef _StepNative = Int32 Function(Pointer<Void>);
typedef _StepDart = int Function(Pointer<Void>);
typedef _FinalizeNative = Int32 Function(Pointer<Void>);
typedef _FinalizeDart = int Function(Pointer<Void>);
typedef _ColCountNative = Int32 Function(Pointer<Void>);
typedef _ColCountDart = int Function(Pointer<Void>);
typedef _ColNameNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColNameDart = Pointer<Utf8> Function(Pointer<Void>, int);
typedef _ColTypeNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColTypeDart = int Function(Pointer<Void>, int);
typedef _ColIntNative = Int64 Function(Pointer<Void>, Int32);
typedef _ColIntDart = int Function(Pointer<Void>, int);
typedef _ColDoubleNative = Double Function(Pointer<Void>, Int32);
typedef _ColDoubleDart = double Function(Pointer<Void>, int);
typedef _ColTextNative = Pointer<Uint8> Function(Pointer<Void>, Int32);
typedef _ColTextDart = Pointer<Uint8> Function(Pointer<Void>, int);
typedef _ColBytesNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColBytesDart = int Function(Pointer<Void>, int);
typedef _ErrmsgNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _ErrmsgDart = Pointer<Utf8> Function(Pointer<Void>);

class _MiniSqlite {
  _MiniSqlite._() {
    final lib = DynamicLibrary.open('libsqlite3.so.0');
    open = lib.lookupFunction<_OpenNative, _OpenDart>('sqlite3_open');
    close = lib.lookupFunction<_CloseNative, _CloseDart>('sqlite3_close');
    prepare = lib.lookupFunction<_PrepareNative, _PrepareDart>(
      'sqlite3_prepare_v2',
    );
    step = lib.lookupFunction<_StepNative, _StepDart>('sqlite3_step');
    finalize = lib.lookupFunction<_FinalizeNative, _FinalizeDart>(
      'sqlite3_finalize',
    );
    colCount = lib.lookupFunction<_ColCountNative, _ColCountDart>(
      'sqlite3_column_count',
    );
    colName = lib.lookupFunction<_ColNameNative, _ColNameDart>(
      'sqlite3_column_name',
    );
    colType = lib.lookupFunction<_ColTypeNative, _ColTypeDart>(
      'sqlite3_column_type',
    );
    colInt = lib.lookupFunction<_ColIntNative, _ColIntDart>(
      'sqlite3_column_int64',
    );
    colDouble = lib.lookupFunction<_ColDoubleNative, _ColDoubleDart>(
      'sqlite3_column_double',
    );
    colText = lib.lookupFunction<_ColTextNative, _ColTextDart>(
      'sqlite3_column_text',
    );
    colBytes = lib.lookupFunction<_ColBytesNative, _ColBytesDart>(
      'sqlite3_column_bytes',
    );
    errmsg = lib.lookupFunction<_ErrmsgNative, _ErrmsgDart>('sqlite3_errmsg');
  }

  static final instance = _MiniSqlite._();

  late final _OpenDart open;
  late final _CloseDart close;
  late final _PrepareDart prepare;
  late final _StepDart step;
  late final _FinalizeDart finalize;
  late final _ColCountDart colCount;
  late final _ColNameDart colName;
  late final _ColTypeDart colType;
  late final _ColIntDart colInt;
  late final _ColDoubleDart colDouble;
  late final _ColTextDart colText;
  late final _ColBytesDart colBytes;
  late final _ErrmsgDart errmsg;
}

List<Map<String, dynamic>> _queryRows(String path, String sql) {
  final s = _MiniSqlite.instance;
  final pathPtr = path.toNativeUtf8();
  final out = calloc<Pointer<Void>>();
  Pointer<Void> db = nullptr;
  Pointer<Void> stmt = nullptr;
  try {
    final openRc = s.open(pathPtr, out);
    db = out.value;
    if (openRc != 0 || db == nullptr) {
      throw StateError('sqlite3_open 失败 rc=$openRc');
    }
    final sqlPtr = sql.toNativeUtf8();
    final stmtOut = calloc<Pointer<Void>>();
    try {
      final prepareRc = s.prepare(db, sqlPtr, -1, stmtOut, nullptr);
      stmt = stmtOut.value;
      if (prepareRc != 0 || stmt == nullptr) {
        throw StateError('SQL 失败：${s.errmsg(db).toDartString()} ← $sql');
      }
    } finally {
      calloc.free(sqlPtr);
      calloc.free(stmtOut);
    }

    final rows = <Map<String, dynamic>>[];
    while (true) {
      final rc = s.step(stmt);
      if (rc == 100) {
        final row = <String, dynamic>{};
        final count = s.colCount(stmt);
        for (var i = 0; i < count; i++) {
          final name = s.colName(stmt, i).toDartString();
          row[name] = switch (s.colType(stmt, i)) {
            1 => s.colInt(stmt, i),
            2 => s.colDouble(stmt, i),
            3 =>
              s.colText(stmt, i) == nullptr
                  ? ''
                  : s
                        .colText(stmt, i)
                        .cast<Utf8>()
                        .toDartString(length: s.colBytes(stmt, i)),
            4 =>
              s.colText(stmt, i) == nullptr
                  ? <int>[]
                  : s
                        .colText(stmt, i)
                        .asTypedList(s.colBytes(stmt, i))
                        .toList(),
            _ => null,
          };
        }
        rows.add(row);
      } else if (rc == 101) {
        break;
      } else {
        throw StateError('SQL 失败：${s.errmsg(db).toDartString()} ← $sql');
      }
    }
    return rows;
  } finally {
    if (stmt != nullptr) s.finalize(stmt);
    if (db != nullptr) s.close(db);
    calloc.free(pathPtr);
    calloc.free(out);
  }
}

/// HaikuoStore 的测试 dbReader：把字节落临时文件，用系统
/// libsqlite3 真读 articlelistrule。无表时按生产 sqflite 读法
/// 的口径抛「没有找到规则表」，其余 SQLite 错误原样抛给仓库
/// 收成「数据库读取失败」。
Future<List<Map<String, dynamic>>> _readArticleRows(List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('hiker_db_reader_');
  final file = File(p.join(dir.path, 'input.db'));
  try {
    await file.writeAsBytes(bytes, flush: true);
    final tables = _queryRows(
      file.path,
      "SELECT name FROM sqlite_master WHERE type='table' AND name='articlelistrule'",
    );
    if (tables.isEmpty) {
      throw const HaikuoFormatException('数据库里没有找到规则表 articlelistrule');
    }
    return _queryRows(file.path, 'SELECT * FROM articlelistrule');
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

List<int> _fixtureBytes(String name) =>
    File('test/fixtures/$name').readAsBytesSync();


/// 把若干条目打成 zip 字节（小数据内存版，archive 编码器）。
List<int> _zipOf(Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((name, bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return ZipEncoder().encode(archive);
}

/// 流式写一个「存储型（不压缩）」zip：条目数据经
/// RandomAccessFile 逐块写，造百 MB 级大包时测试自身也不爆
/// 内存。zeros 条目只给字节数、内容全零（分块喂 CRC 与写盘）。
Future<File> _writeStoredZip(
  String dirPath,
  String fileName,
  List<({String name, List<int>? bytes, int? zeroBytes})> entries,
) async {
  final file = File(p.join(dirPath, fileName));
  final raf = await file.open(mode: FileMode.write);
  final central = BytesBuilder();
  final zeroChunk = Uint8List(1 << 20);
  var offset = 0;
  try {
    for (final entry in entries) {
      final nameBytes = utf8.encode(entry.name);
      final size = entry.bytes?.length ?? entry.zeroBytes!;
      var crc = 0;
      if (entry.bytes != null) {
        crc = getCrc32(entry.bytes!);
      } else {
        var remaining = size;
        while (remaining > 0) {
          final n = remaining > zeroChunk.length ? zeroChunk.length : remaining;
          crc = getCrc32(Uint8List.sublistView(zeroChunk, 0, n), crc);
          remaining -= n;
        }
      }
      final entryOffset = offset;
      final local = ByteData(30)
        ..setUint32(0, 0x04034b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(12, 0x21, Endian.little)
        ..setUint32(14, crc, Endian.little)
        ..setUint32(18, size, Endian.little)
        ..setUint32(22, size, Endian.little)
        ..setUint16(26, nameBytes.length, Endian.little);
      await raf.writeFrom(local.buffer.asUint8List());
      await raf.writeFrom(nameBytes);
      offset += 30 + nameBytes.length;
      if (entry.bytes != null) {
        await raf.writeFrom(entry.bytes!);
      } else {
        var remaining = size;
        while (remaining > 0) {
          final n = remaining > zeroChunk.length ? zeroChunk.length : remaining;
          await raf.writeFrom(Uint8List.sublistView(zeroChunk, 0, n));
          remaining -= n;
        }
      }
      offset += size;
      final cd = ByteData(46)
        ..setUint32(0, 0x02014b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 20, Endian.little)
        ..setUint16(14, 0x21, Endian.little)
        ..setUint32(16, crc, Endian.little)
        ..setUint32(20, size, Endian.little)
        ..setUint32(24, size, Endian.little)
        ..setUint16(28, nameBytes.length, Endian.little)
        ..setUint32(42, entryOffset, Endian.little);
      central.add(cd.buffer.asUint8List());
      central.add(nameBytes);
    }
    final cdBytes = central.toBytes();
    final cdOffset = offset;
    await raf.writeFrom(cdBytes);
    final eocd = ByteData(22)
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(8, entries.length, Endian.little)
      ..setUint16(10, entries.length, Endian.little)
      ..setUint32(12, cdBytes.length, Endian.little)
      ..setUint32(16, cdOffset, Endian.little);
    await raf.writeFrom(eocd.buffer.asUint8List());
  } finally {
    await raf.close();
  }
  return file;
}

/// 假炸弹包：中央目录里声明「解压 300MB、只占 200KB」的
/// deflate 条目（数据区填等长杂字节）。守卫看目录元数据就该
/// 在解压前拦下，文件本体很小、造起来快。
Future<File> _writeFakeBombZip(String dirPath, String fileName) async {
  final file = File(p.join(dirPath, fileName));
  const name = 'data/filler.bin';
  final nameBytes = utf8.encode(name);
  const declaredSize = 300 * 1024 * 1024;
  const declaredComp = 200 * 1024;
  final junk = Uint8List(declaredComp);
  for (var i = 0; i < junk.length; i++) {
    junk[i] = (i * 31 + 7) & 0xff;
  }
  final local = ByteData(30)
    ..setUint32(0, 0x04034b50, Endian.little)
    ..setUint16(4, 20, Endian.little)
    ..setUint16(8, 8, Endian.little) // method 8 = deflate
    ..setUint16(12, 0x21, Endian.little)
    ..setUint32(18, declaredComp, Endian.little)
    ..setUint32(22, declaredSize, Endian.little)
    ..setUint16(26, nameBytes.length, Endian.little);
  final cd = ByteData(46)
    ..setUint32(0, 0x02014b50, Endian.little)
    ..setUint16(4, 20, Endian.little)
    ..setUint16(6, 20, Endian.little)
    ..setUint16(10, 8, Endian.little)
    ..setUint16(14, 0x21, Endian.little)
    ..setUint32(20, declaredComp, Endian.little)
    ..setUint32(24, declaredSize, Endian.little)
    ..setUint16(28, nameBytes.length, Endian.little);
  final cdOffset = 30 + nameBytes.length + declaredComp;
  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint32(12, 46 + nameBytes.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little);
  final out = BytesBuilder()
    ..add(local.buffer.asUint8List())
    ..add(nameBytes)
    ..add(junk)
    ..add(cd.buffer.asUint8List())
    ..add(nameBytes)
    ..add(eocd.buffer.asUint8List());
  await file.writeAsBytes(out.toBytes(), flush: true);
  return file;
}

int _currentRssKb() {
  final status = File('/proc/self/status').readAsStringSync();
  for (final line in status.split('\n')) {
    if (line.startsWith('VmRSS:')) {
      return int.parse(line.split(RegExp(r'\s+'))[1]);
    }
  }
  return 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory scratch;
  late HaikuoStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('hiker_zip_store_');
    scratch = await Directory.systemTemp.createTemp('hiker_zip_files_');
    store = HaikuoStore(rootOverride: root, dbReader: _readArticleRows);
    LocalFileImportService.instance.hikerStoreOverride = store;
    ExternalFileIntakeService.instance.hikerStoreOverride = store;
  });

  tearDown(() async {
    LocalFileImportService.instance.hikerStoreOverride = null;
    ExternalFileIntakeService.instance.hikerStoreOverride = null;
    for (final dir in [root, scratch]) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  Future<File> writeFile(String name, List<int> bytes) async {
    final file = File(p.join(scratch.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  List<int> goodBackupZip() => _zipOf({
    'backup/hiker_backup.db': _fixtureBytes('hiker_backup_full.db'),
    'rules/jable.json': _fixtureBytes('hiker_rule_jable.json'),
    'rules/jable.txt': _fixtureBytes('hiker_rule_jable.json'),
  });

  group('zip 识别与分流', () {
    test('isZipBytes 只认三种 PK 头', () {
      expect(isZipBytes([0x50, 0x4B, 0x03, 0x04]), isTrue);
      expect(isZipBytes([0x50, 0x4B, 0x05, 0x06]), isTrue);
      expect(isZipBytes([0x50, 0x4B, 0x07, 0x08]), isTrue);
      expect(isZipBytes([0x50, 0x4B, 0x01, 0x02]), isFalse);
      expect(isZipBytes(utf8.encode('SQLite format 3')), isFalse);
      expect(isZipBytes([0x50]), isFalse);
    });

    test('不是 zip 返回 null 不抢：db 文件与文本文件照旧', () async {
      final db = await writeFile('x.db', _fixtureBytes('hiker_backup_full.db'));
      expect(
        await tryImportHikerZipFile(path: db.path, sourceName: 'x.db', store: store),
        isNull,
      );
      final txt = await writeFile('x.txt', utf8.encode('普通文本'));
      expect(
        await tryImportHikerZipFile(path: txt.path, sourceName: 'x.txt', store: store),
        isNull,
      );
    });

    test('外部打开分流：zip 扩展名与 PK 文件头都归备份包链', () {
      expect(
        routeExternalIntakeFile('hikerV8.83.zip'),
        ExternalIntakeRoute.zipBackup,
      );
      expect(
        routeExternalIntakeFile('改名.bin', head: [0x50, 0x4B, 0x03, 0x04]),
        ExternalIntakeRoute.zipBackup,
      );
      // 既有分流不许被 zip 抢走
      expect(routeExternalIntakeFile('a.db'), ExternalIntakeRoute.library);
      expect(routeExternalIntakeFile('a.json'), ExternalIntakeRoute.text);
      expect(
        routeExternalIntakeFile('a.txt', head: utf8.encode('SQLite format 3')),
        ExternalIntakeRoute.library,
      );
    });
  });

  group('① 结构正确的备份包全链导通', () {
    test('库（子目录）＋散件 json/txt：先库后散件、一份汇总', () async {
      final zip = await writeFile('备份.zip', goodBackupZip());
      final outcome = await importHikerZipFile(
        path: zip.path,
        sourceName: '备份.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isTrue, reason: outcome.message);
      final names = outcome.programs.map((e) => e.name).toSet();
      expect(names, containsAll(['夹具全字段站', '夹具极简站', 'Jable']));
      expect(outcome.message, contains('已从压缩包导入'));
      expect(outcome.message, contains('数据库'));
      expect(outcome.siteIds.length, outcome.programs.length);
      // 仓库里真落了账
      final stored = await store.list();
      expect(stored.map((e) => e.name).toSet(), containsAll(names));
    });

    test('内嵌 zip（script-rule 式）：里层库照样直迁', () async {
      final inner = _zipOf({'hiker.db': _fixtureBytes('hiker_backup_full.db')});
      final outer = _zipOf({'script-rule.zip': inner});
      final zip = await writeFile('外层.zip', outer);
      final outcome = await importHikerZipFile(
        path: zip.path,
        sourceName: '外层.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isTrue, reason: outcome.message);
      expect(
        outcome.programs.map((e) => e.name).toSet(),
        containsAll(['夹具全字段站', '夹具极简站']),
      );
    });

    test('统一分发（批量字节链）与外部打开链都吃 zip', () async {
      final bytes = goodBackupZip();
      final batch = await LocalFileImportService.instance.importPickedFiles([
        (name: '备份.zip', bytes: bytes, error: null),
      ]);
      expect(batch.successCount, 1, reason: batch.summaryText);
      expect(batch.failureCount, 0);
      expect(
        batch.results.single.sites.map((s) => s.name).toSet(),
        containsAll(['夹具全字段站', 'Jable']),
      );

      final zip = await writeFile('hikerV.zip', bytes);
      final intake = await ExternalFileIntakeService.instance.importFile(
        name: 'hikerV.zip',
        path: zip.path,
      );
      expect(intake.ok, isTrue, reason: intake.message);
      expect(intake.siteIds, isNotEmpty);
    });

    test('db 直迁路径版回归：按路径导入不再整份读字节也照常', () async {
      final db = await writeFile(
        'hiker_backup_full.db',
        _fixtureBytes('hiker_backup_full.db'),
      );
      final result = await store.importDbFile(db.path, origin: '数据库文件');
      expect(result.total, greaterThanOrEqualTo(2));
      expect(
        [...result.added, ...result.updated].map((e) => e.name).toSet(),
        containsAll(['夹具全字段站', '夹具极简站']),
      );
    });
  });

  group('③ 坏包五件：逐一中文报错、进程存活', () {
    test('截断包：目录读不出，报已损坏', () async {
      final bytes = goodBackupZip();
      final cut = await writeFile('截断.zip', bytes.sublist(0, bytes.length * 55 ~/ 100));
      final outcome = await importHikerZipFile(
        path: cut.path,
        sourceName: '截断.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isFalse);
      expect(outcome.message, contains('损坏'));
    });

    test('坏 CRC：存储型条目改一字节，校验失败点名', () async {
      final content = _fixtureBytes('hiker_rule_jable.json');
      final entry = ArchiveFile('jable.json', content.length, content)
        ..compression = CompressionType.none;
      final zipBytes = ZipEncoder().encode(Archive()..addFile(entry));
      // 在本地条目数据区里找内容原样字节，改掉一字节（中央
      // 目录的 CRC 保持原值）→ 解压后 CRC 必然对不上。
      final marker = utf8.encode('find_rule');
      var at = -1;
      for (var i = 0; i + marker.length <= zipBytes.length; i++) {
        var hit = true;
        for (var j = 0; j < marker.length; j++) {
          if (zipBytes[i + j] != marker[j]) {
            hit = false;
            break;
          }
        }
        if (hit) {
          at = i;
          break;
        }
      }
      expect(at, greaterThan(0));
      final corrupted = [...zipBytes];
      corrupted[at + marker.length + 2] ^= 0xFF;
      final zip = await writeFile('坏校验.zip', corrupted);
      final outcome = await importHikerZipFile(
        path: zip.path,
        sourceName: '坏校验.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isFalse, reason: outcome.message);
      expect(outcome.message, contains('校验失败'));
    });

    test('解压炸弹：目录元数据压缩比异常，解压前拦下', () async {
      final bomb = await _writeFakeBombZip(scratch.path, '炸弹.zip');
      final outcome = await importHikerZipFile(
        path: bomb.path,
        sourceName: '炸弹.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isFalse);
      expect(outcome.message, contains('压缩比例异常'));
    });

    test('空包：报压缩包是空的', () async {
      final zip = await writeFile('空包.zip', ZipEncoder().encode(Archive()));
      final outcome = await importHikerZipFile(
        path: zip.path,
        sourceName: '空包.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isFalse);
      expect(outcome.message, contains('压缩包是空的'));
    });

    test('纯无关内容：点名包里实际有什么，不报笼统无法识别', () async {
      final zip = await writeFile(
        '无关.zip',
        _zipOf({
          'photo.jpg': [1, 2, 3, 4],
          'movie.mp4': [5, 6, 7, 8],
        }),
      );
      final outcome = await importHikerZipFile(
        path: zip.path,
        sourceName: '无关.zip',
        store: store,
      );
      expect(outcome, isNotNull);
      expect(outcome!.ok, isFalse);
      expect(outcome.message, contains('photo.jpg'));
      expect(outcome.message, contains('不是规则内容'));
      expect(outcome.message, isNot(contains('无法识别')));
    });
  });

  group('② 162MB 量级大包：不崩、内存有界', () {
    test(
      '约 210MB 存储型大包（170MB 填充＋40MB 伪库＋真库＋散件）全链导入',
      () async {
        final big = await _writeStoredZip(scratch.path, '大包.zip', [
          (name: 'cache/media.bin', bytes: null, zeroBytes: 170 * 1024 * 1024),
          (name: 'big/fake.db', bytes: null, zeroBytes: 40 * 1024 * 1024),
          (name: 'real.db', bytes: _fixtureBytes('hiker_backup_full.db'), zeroBytes: null),
          (name: 'jable.json', bytes: _fixtureBytes('hiker_rule_jable.json'), zeroBytes: null),
        ]);
        expect(await big.length(), greaterThan(200 * 1024 * 1024));

        var peakDeltaMb = 0.0;
        final watch = Platform.isLinux
            ? () {
                final before = _currentRssKb();
                var peak = before;
                final timer = Timer.periodic(const Duration(milliseconds: 40), (_) {
                  final now = _currentRssKb();
                  if (now > peak) peak = now;
                });
                return (timer: timer, deltaMb: () => (peak - before) / 1024);
              }()
            : null;

        final outcome = await importHikerZipFile(
          path: big.path,
          sourceName: '大包.zip',
          store: store,
        );
        watch?.timer.cancel();
        if (watch != null) peakDeltaMb = watch.deltaMb();

        expect(outcome, isNotNull);
        expect(outcome!.ok, isTrue, reason: outcome.message);
        expect(
          outcome.programs.map((e) => e.name).toSet(),
          containsAll(['夹具全字段站', '夹具极简站', 'Jable']),
        );
        // 40MB 零填充伪库被探出不是海阔库、点名跳过（没带崩）
        expect(outcome.message, contains('不是海阔规则库'));
        // 内存有界：整条链任何一环把大包/大条目整份载入都会
        // 冲出这个量级（光是 170MB 填充整读就 ≥170MB）。
        if (Platform.isLinux) {
          expect(peakDeltaMb, lessThan(120), reason: '导入期 RSS 增量 ${peakDeltaMb.toStringAsFixed(1)}MB');
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });
}
