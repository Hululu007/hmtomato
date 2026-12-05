// 挂载库死链接检测＋删除＋回补测试（2026-12-05）：
// 判定硬线（只删 404/410＋DNS 不存在；超时/5xx/403/
// m3u8 无 #EXT 一律待复检永不删）、who's 老域名豁免、
// 三格式删除落法、删后回补（探活过才落库）与整库备份
// 回滚，全部对真 SQLite 文件＋本地假源服务器跑。
//
// 真库假件说明同 actress_magnet_library_test：本机装
// 不上 sqflite_common_ffi，用 dart:ffi 直连 libsqlite3
// 实现 Database 接口（仅测试用），引擎开库走注入接缝
// 吃这份假件；探活判定走本地 HttpServer 假源（本机出
// 口不通，真链接探活属未验，见报告）。
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'package:fqapp/actress/actress_deadlink_purge.dart';
import 'package:fqapp/actress/actress_foreign_db.dart';


// ---------------------------------------------------------------------------
// libsqlite3 FFI 绑定（最小集，拷自 actress_magnet_library_test 的真库假件）
// ---------------------------------------------------------------------------

typedef _OpenNative = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _OpenDart = int Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CloseNative = Int32 Function(Pointer<Void>);
typedef _CloseDart = int Function(Pointer<Void>);
typedef _PrepareNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Utf8>,
      Int32,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Utf8>>,
    );
typedef _PrepareDart =
    int Function(
      Pointer<Void>,
      Pointer<Utf8>,
      int,
      Pointer<Pointer<Void>>,
      Pointer<Pointer<Utf8>>,
    );
typedef _BindTextNative =
    Int32 Function(Pointer<Void>, Int32, Pointer<Utf8>, Int32, Pointer<Void>);
typedef _BindTextDart =
    int Function(Pointer<Void>, int, Pointer<Utf8>, int, Pointer<Void>);
typedef _BindIntNative = Int32 Function(Pointer<Void>, Int32, Int64);
typedef _BindIntDart = int Function(Pointer<Void>, int, int);
typedef _BindDoubleNative = Int32 Function(Pointer<Void>, Int32, Double);
typedef _BindDoubleDart = int Function(Pointer<Void>, int, double);
typedef _BindNullNative = Int32 Function(Pointer<Void>, Int32);
typedef _BindNullDart = int Function(Pointer<Void>, int);
typedef _BindBlobNative =
    Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Int32, Pointer<Void>);
typedef _BindBlobDart =
    int Function(Pointer<Void>, int, Pointer<Void>, int, Pointer<Void>);
typedef _StepNative = Int32 Function(Pointer<Void>);
typedef _StepDart = int Function(Pointer<Void>);
typedef _FinalizeNative = Int32 Function(Pointer<Void>);
typedef _FinalizeDart = int Function(Pointer<Void>);
typedef _ParamCountNative = Int32 Function(Pointer<Void>);
typedef _ParamCountDart = int Function(Pointer<Void>);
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
typedef _ColBlobNative = Pointer<Void> Function(Pointer<Void>, Int32);
typedef _ColBlobDart = Pointer<Void> Function(Pointer<Void>, int);
typedef _ColBytesNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColBytesDart = int Function(Pointer<Void>, int);
typedef _ErrmsgNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _ErrmsgDart = Pointer<Utf8> Function(Pointer<Void>);
typedef _ChangesNative = Int32 Function(Pointer<Void>);
typedef _ChangesDart = int Function(Pointer<Void>);
typedef _LastRowidNative = Int64 Function(Pointer<Void>);
typedef _LastRowidDart = int Function(Pointer<Void>);

class _Sqlite {
  _Sqlite._() {
    final lib = DynamicLibrary.open('libsqlite3.so.0');
    open = lib.lookupFunction<_OpenNative, _OpenDart>('sqlite3_open');
    close = lib.lookupFunction<_CloseNative, _CloseDart>('sqlite3_close');
    prepare = lib.lookupFunction<_PrepareNative, _PrepareDart>(
      'sqlite3_prepare_v2',
    );
    bindText = lib.lookupFunction<_BindTextNative, _BindTextDart>(
      'sqlite3_bind_text',
    );
    bindInt = lib.lookupFunction<_BindIntNative, _BindIntDart>(
      'sqlite3_bind_int64',
    );
    bindDouble = lib.lookupFunction<_BindDoubleNative, _BindDoubleDart>(
      'sqlite3_bind_double',
    );
    bindNull = lib.lookupFunction<_BindNullNative, _BindNullDart>(
      'sqlite3_bind_null',
    );
    bindBlob = lib.lookupFunction<_BindBlobNative, _BindBlobDart>(
      'sqlite3_bind_blob',
    );
    step = lib.lookupFunction<_StepNative, _StepDart>('sqlite3_step');
    finalize = lib.lookupFunction<_FinalizeNative, _FinalizeDart>(
      'sqlite3_finalize',
    );
    paramCount = lib.lookupFunction<_ParamCountNative, _ParamCountDart>(
      'sqlite3_bind_parameter_count',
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
    colBlob = lib.lookupFunction<_ColBlobNative, _ColBlobDart>(
      'sqlite3_column_blob',
    );
    colBytes = lib.lookupFunction<_ColBytesNative, _ColBytesDart>(
      'sqlite3_column_bytes',
    );
    errmsg = lib.lookupFunction<_ErrmsgNative, _ErrmsgDart>('sqlite3_errmsg');
    changes = lib.lookupFunction<_ChangesNative, _ChangesDart>(
      'sqlite3_changes',
    );
    lastRowid = lib.lookupFunction<_LastRowidNative, _LastRowidDart>(
      'sqlite3_last_insert_rowid',
    );
  }

  static final instance = _Sqlite._();

  late final _OpenDart open;
  late final _CloseDart close;
  late final _PrepareDart prepare;
  late final _BindTextDart bindText;
  late final _BindIntDart bindInt;
  late final _BindDoubleDart bindDouble;
  late final _BindNullDart bindNull;
  late final _BindBlobDart bindBlob;
  late final _StepDart step;
  late final _FinalizeDart finalize;
  late final _ParamCountDart paramCount;
  late final _ColCountDart colCount;
  late final _ColNameDart colName;
  late final _ColTypeDart colType;
  late final _ColIntDart colInt;
  late final _ColDoubleDart colDouble;
  late final _ColTextDart colText;
  late final _ColBlobDart colBlob;
  late final _ColBytesDart colBytes;
  late final _ErrmsgDart errmsg;
  late final _ChangesDart changes;
  late final _LastRowidDart lastRowid;
}

const _sqliteRow = 100;
const _sqliteDone = 101;

/// 真 SQLite 文件上的 sqflite Database 假件（测试专用）。
class FfiDatabase implements Database, Transaction {
  FfiDatabase._(this._handle, this.path);

  final Pointer<Void> _handle;

  @override
  final String path;

  var _open = true;
  var _txnDepth = 0;

  static Future<FfiDatabase> open(String path) async {
    final s = _Sqlite.instance;
    final namePtr = path.toNativeUtf8();
    final out = calloc<Pointer<Void>>();
    try {
      final rc = s.open(namePtr, out);
      if (rc != 0) {
        throw StateError('sqlite3_open($path) 失败 rc=$rc');
      }
      return FfiDatabase._(out.value, path);
    } finally {
      calloc.free(namePtr);
      calloc.free(out);
    }
  }

  @override
  bool get isOpen => _open;

  String get _errorMessage => _Sqlite.instance.errmsg(_handle).toDartString();

  Pointer<Void> _prepare(String sql, List<Object?>? arguments) {
    final s = _Sqlite.instance;
    final sqlPtr = sql.toNativeUtf8();
    final stmtOut = calloc<Pointer<Void>>();
    try {
      final rc = s.prepare(_handle, sqlPtr, -1, stmtOut, nullptr);
      if (rc != 0) {
        throw StateError('SQL 失败：$_errorMessage ← $sql');
      }
      final stmt = stmtOut.value;
      final count = s.paramCount(stmt);
      final args = arguments ?? const [];
      if (args.length > count) {
        s.finalize(stmt);
        throw StateError('参数个数多于占位符：$sql');
      }
      for (var i = 0; i < args.length; i++) {
        _bind(stmt, i + 1, args[i]);
      }
      return stmt;
    } finally {
      calloc.free(sqlPtr);
      calloc.free(stmtOut);
    }
  }

  void _bind(Pointer<Void> stmt, int index, Object? value) {
    final s = _Sqlite.instance;
    if (value == null) {
      s.bindNull(stmt, index);
    } else if (value is int) {
      s.bindInt(stmt, index, value);
    } else if (value is bool) {
      s.bindInt(stmt, index, value ? 1 : 0);
    } else if (value is double) {
      s.bindDouble(stmt, index, value);
    } else if (value is Uint8List) {
      final ptr = calloc<Uint8>(value.isEmpty ? 1 : value.length);
      try {
        ptr.asTypedList(value.length).setAll(0, value);
        // SQLITE_STATIC（nullptr 析构）：step 在 free 前已跑完。
        s.bindBlob(stmt, index, ptr.cast<Void>(), value.length, nullptr);
      } finally {
        // blob 字节在 step 前不能释放：本假件 step 紧随其后且
        // 同步执行完才返回，释放放在 _run 里做不到，改为泄漏
        // 这一小块（测试进程短命，可接受）。
      }
    } else {
      final ptr = value.toString().toNativeUtf8();
      s.bindText(stmt, index, ptr, -1, nullptr);
      // SQLITE_STATIC：step 同步跑完后才释放（见 _run 的同步性）。
      _pendingFree.add(ptr);
    }
  }

  final _pendingFree = <Pointer<Utf8>>[];

  void _flushPendingFree() {
    for (final ptr in _pendingFree) {
      calloc.free(ptr);
    }
    _pendingFree.clear();
  }

  /// 同步跑完一条语句：查询回全部行，非查询回受影响行数。
  ({List<Map<String, Object?>> rows, int changes, int rowId}) _run(
    String sql,
    List<Object?>? arguments,
  ) {
    final s = _Sqlite.instance;
    final stmt = _prepare(sql, arguments);
    try {
      final rows = <Map<String, Object?>>[];
      while (true) {
        final rc = s.step(stmt);
        if (rc == _sqliteRow) {
          final row = <String, Object?>{};
          final n = s.colCount(stmt);
          for (var i = 0; i < n; i++) {
            row[s.colName(stmt, i).toDartString()] = _column(stmt, i);
          }
          rows.add(row);
        } else if (rc == _sqliteDone) {
          break;
        } else {
          throw StateError('SQL 失败：$_errorMessage ← $sql');
        }
      }
      return (
        rows: rows,
        changes: s.changes(_handle),
        rowId: s.lastRowid(_handle),
      );
    } finally {
      s.finalize(stmt);
      _flushPendingFree();
    }
  }

  Object? _column(Pointer<Void> stmt, int i) {
    final s = _Sqlite.instance;
    switch (s.colType(stmt, i)) {
      case 1:
        return s.colInt(stmt, i);
      case 2:
        return s.colDouble(stmt, i);
      case 3:
        final ptr = s.colText(stmt, i);
        if (ptr == nullptr) return '';
        return ptr.cast<Utf8>().toDartString(length: s.colBytes(stmt, i));
      case 4:
        final bytes = s.colBytes(stmt, i);
        final ptr = s.colBlob(stmt, i);
        if (ptr == nullptr || bytes == 0) return Uint8List(0);
        return Uint8List.fromList(ptr.cast<Uint8>().asTypedList(bytes));
      default:
        return null;
    }
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    _run(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async => _run(sql, arguments).rows;

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async =>
      _run(sql, arguments).changes;

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async =>
      _run(sql, arguments).changes;

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async =>
      _run(sql, arguments).rowId;

  String _conflict(ConflictAlgorithm? algorithm) => switch (algorithm) {
    ConflictAlgorithm.ignore => ' OR IGNORE',
    ConflictAlgorithm.replace => ' OR REPLACE',
    ConflictAlgorithm.rollback => ' OR ROLLBACK',
    ConflictAlgorithm.abort => ' OR ABORT',
    ConflictAlgorithm.fail => ' OR FAIL',
    null => '',
  };

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final columns = values.keys.toList();
    final sql =
        'INSERT${_conflict(conflictAlgorithm)} INTO $table '
        '(${columns.join(', ')}) VALUES (${List.filled(columns.length, '?').join(', ')})';
    return _run(sql, values.values.toList()).rowId;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final sets = [for (final key in values.keys) '$key = ?'].join(', ');
    final sql =
        'UPDATE${_conflict(conflictAlgorithm)} $table SET $sets'
        '${where == null ? '' : ' WHERE $where'}';
    return _run(sql, [...values.values, ...?whereArgs]).changes;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final sql = 'DELETE FROM $table${where == null ? '' : ' WHERE $where'}';
    return _run(sql, whereArgs).changes;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final buffer = StringBuffer(
      'SELECT ${distinct == true ? 'DISTINCT ' : ''}'
      '${columns == null || columns.isEmpty ? '*' : columns.join(', ')} '
      'FROM $table',
    );
    if (where != null) buffer.write(' WHERE $where');
    if (groupBy != null) buffer.write(' GROUP BY $groupBy');
    if (having != null) buffer.write(' HAVING $having');
    if (orderBy != null) buffer.write(' ORDER BY $orderBy');
    if (limit != null) buffer.write(' LIMIT $limit');
    if (offset != null) buffer.write(' OFFSET $offset');
    return _run(buffer.toString(), whereArgs).rows;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    if (_txnDepth > 0) return action(this);
    await execute(exclusive == false ? 'BEGIN' : 'BEGIN EXCLUSIVE');
    _txnDepth++;
    try {
      final result = await action(this);
      await execute('COMMIT');
      return result;
    } catch (e) {
      try {
        await execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    } finally {
      _txnDepth--;
    }
  }

  @override
  Batch batch() => _FfiBatch(this);

  @override
  Future<void> close() async {
    if (!_open) return;
    _open = false;
    _Sqlite.instance.close(_handle);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FfiDatabase 未实现：${invocation.memberName}');
}

class _FfiBatch implements Batch {
  _FfiBatch(this._db);

  final FfiDatabase _db;
  final _ops = <(String, List<Object?>?)>[];

  @override
  void execute(String sql, [List<Object?>? arguments]) {
    _ops.add((sql, arguments));
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    final ops = List.of(_ops);
    _ops.clear();
    await _db.transaction((txn) async {
      for (final (sql, args) in ops) {
        await txn.execute(sql, args);
      }
    });
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('_FfiBatch 未实现：${invocation.memberName}');
}

// ---------------------------------------------------------------------------
// 假源服务器 / 假探针 / 假回补源 / 建库助手
// ---------------------------------------------------------------------------

/// 本地假源：按路径给固定应答，探针判定全走它。
class _FakeServer {
  HttpServer? _server;

  int get port => _server!.port;

  String url(String p) => 'http://127.0.0.1:$port$p';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) async {
      final p = request.uri.path;
      try {
        if (p == '/ok.m3u8') {
          request.response.statusCode = 200;
          request.response.write('#EXTM3U\n#EXT-X-VERSION:3\n');
        } else if (p == '/ok.mp4') {
          request.response.statusCode = 200;
          request.response.add(const [1, 2, 3, 4]);
        } else if (p == '/gone') {
          request.response.statusCode = 404;
        } else if (p == '/gone410') {
          request.response.statusCode = 410;
        } else if (p == '/err') {
          request.response.statusCode = 500;
        } else if (p == '/forbid') {
          request.response.statusCode = 403;
        } else if (p == '/notm3u.m3u8') {
          request.response.statusCode = 200;
          request.response.write('<html>blocked</html>');
        } else if (p == '/slow') {
          await Future<void>.delayed(const Duration(seconds: 9));
          request.response.statusCode = 200;
          request.response.write('#EXTM3U\n');
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      } catch (_) {
        // 客户端超时先断开时写应答会抛，假源吞掉即可。
      }
    });
  }

  Future<void> stop() async {
    await _server?.close(force: true);
  }
}

/// 假探针：按 URL 查表给判定，并记调用（验去重/豁免
/// 不探活）。
class _FakeProber {
  _FakeProber(this.verdicts, {this.fallback = LinkVerdict.recheck});

  final Map<String, LinkVerdict> verdicts;
  final LinkVerdict fallback;
  final List<String> calls = [];

  Future<LinkProbeOutcome> call(String url) async {
    calls.add(url);
    return LinkProbeOutcome(verdicts[url] ?? fallback);
  }
}

/// 假回补源：按番号查表给候选线。
class _FakeRefillSource implements DeadlinkRefillSource {
  _FakeRefillSource(this.byCode);

  final Map<String, List<RefillLine>> byCode;
  final List<String> asked = [];

  @override
  Future<List<RefillLine>> fetchByCode(String code) async {
    asked.add(code);
    return byCode[code] ?? const [];
  }
}

Future<Database> _ffiOpener(String dbPath, {required bool readOnly}) =>
    FfiDatabase.open(dbPath);

DeadlinkPurgeService _service({
  required DeadlinkProber prober,
  DeadlinkRefillSource? refillSource,
}) {
  return DeadlinkPurgeService(
    prober: prober,
    refillSource: refillSource ?? const UnavailableRefillSource(),
    opener: _ffiOpener,
    hostMinInterval: Duration.zero,
  );
}

Future<String> _resultsDb(
  Directory dir,
  String name,
  List<Map<String, Object?>> rows,
) async {
  final dbPath = path.join(dir.path, name);
  final db = await FfiDatabase.open(dbPath);
  await db.execute('CREATE TABLE results ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, fanhao TEXT, '
      'title TEXT, clean_title TEXT, main_cate TEXT, '
      'sub_cate TEXT, url TEXT, video_url TEXT, '
      'magnet_list TEXT, is_youma TEXT, time TEXT)');
  for (final row in rows) {
    await db.rawInsert(
      'INSERT INTO results (fanhao, title, clean_title, '
      'main_cate, sub_cate, url, video_url, magnet_list, '
      'is_youma, time) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        row['fanhao'],
        row['title'],
        row['clean_title'],
        row['main_cate'] ?? '有码',
        row['sub_cate'] ?? '',
        row['url'] ?? '',
        row['video_url'] ?? '',
        row['magnet_list'] ?? '[]',
        row['is_youma'] ?? '',
        row['time'] ?? '',
      ],
    );
  }
  await db.close();
  return dbPath;
}

Future<String> _liyingDb(
  Directory dir,
  String name,
  List<Map<String, Object?>> rows,
) async {
  final dbPath = path.join(dir.path, name);
  final db = await FfiDatabase.open(dbPath);
  await db.execute('CREATE TABLE videos ('
      'vod_id TEXT, vod_name TEXT, vod_pic TEXT, '
      'type_name TEXT, vod_remarks TEXT, vod_play_url TEXT)');
  for (final row in rows) {
    await db.rawInsert(
      'INSERT INTO videos (vod_id, vod_name, vod_pic, '
      'type_name, vod_remarks, vod_play_url) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        row['vod_id'],
        row['vod_name'],
        row['vod_pic'] ?? '',
        row['type_name'] ?? '有码',
        row['vod_remarks'] ?? '',
        row['vod_play_url'] ?? '',
      ],
    );
  }
  await db.close();
  return dbPath;
}

Future<String> _ownDb(
  Directory dir,
  String name, {
  required List<Map<String, Object?>> videos,
  List<Map<String, Object?>> playUrls = const [],
  bool withPlayTable = true,
}) async {
  final dbPath = path.join(dir.path, name);
  final db = await FfiDatabase.open(dbPath);
  await db.execute('CREATE TABLE schema_meta (key TEXT, value TEXT)');
  await db.execute('CREATE TABLE videos ('
      'vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, '
      'm3u8_url TEXT, vod_play_url TEXT, type_name TEXT)');
  await db.execute('CREATE TABLE actresses (name TEXT)');
  if (withPlayTable) {
    await db.execute('CREATE TABLE video_play_urls ('
        'vod_id TEXT, play_url TEXT, play_from TEXT, '
        'PRIMARY KEY (vod_id, play_url))');
  }
  for (final row in videos) {
    await db.rawInsert(
      'INSERT INTO videos (vod_id, title, pic_url, m3u8_url, '
      'vod_play_url, type_name) VALUES (?, ?, ?, ?, ?, ?)',
      [
        row['vod_id'],
        row['title'],
        row['pic_url'] ?? '',
        row['m3u8_url'] ?? '',
        row['vod_play_url'] ?? '',
        row['type_name'] ?? '有码',
      ],
    );
  }
  for (final row in playUrls) {
    await db.rawInsert(
      'INSERT INTO video_play_urls (vod_id, play_url, play_from) '
      'VALUES (?, ?, ?)',
      [row['vod_id'], row['play_url'], row['play_from'] ?? ''],
    );
  }
  await db.close();
  return dbPath;
}

Future<List<Map<String, Object?>>> _query(
  String dbPath,
  String sql, [
  List<Object?> args = const [],
]) async {
  final db = await FfiDatabase.open(dbPath);
  try {
    return await db.rawQuery(sql, args);
  } finally {
    await db.close();
  }
}

Future<int> _count(String dbPath, String sql) async {
  final rows = await _query(dbPath, sql);
  return (rows.first.values.first as num).toInt();
}

// ---------------------------------------------------------------------------
// 测试
// ---------------------------------------------------------------------------

void main() {
  // 注意：不用 TestWidgetsFlutterBinding——它会把
  // HttpClient 换成恒回 400 的假件，探针真打本地假源
  // 的用例会被它污染（判定全落待复检假绿）。

  late Directory dir;
  late _FakeServer server;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('deadlink_test_');
    server = _FakeServer();
    await server.start();
  });

  tearDown(() async {
    await server.stop();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('探针判定口径（真探针打本地假源）', () {
    test('200 带 #EXT 的 m3u8 与普通文件算活、跳转算活', () async {
      expect(
        (await defaultDeadlinkProbe(server.url('/ok.m3u8'))).verdict,
        LinkVerdict.alive,
      );
      expect(
        (await defaultDeadlinkProbe(server.url('/ok.mp4'))).verdict,
        LinkVerdict.alive,
      );
    });

    test('404/410 是确定性死亡', () async {
      expect(
        (await defaultDeadlinkProbe(server.url('/gone'))).verdict,
        LinkVerdict.deadCertain,
      );
      expect(
        (await defaultDeadlinkProbe(server.url('/gone410'))).verdict,
        LinkVerdict.deadCertain,
      );
    });

    test('500/403/m3u8 回 200 无 #EXT 都是待复检、永不删', () async {
      expect(
        (await defaultDeadlinkProbe(server.url('/err'))).verdict,
        LinkVerdict.recheck,
      );
      expect(
        (await defaultDeadlinkProbe(server.url('/forbid'))).verdict,
        LinkVerdict.recheck,
      );
      expect(
        (await defaultDeadlinkProbe(server.url('/notm3u.m3u8'))).verdict,
        LinkVerdict.recheck,
      );
    });

    test('超时是待复检', () async {
      final outcome = await defaultDeadlinkProbe(
        server.url('/slow'),
        timeout: const Duration(seconds: 2),
      );
      expect(outcome.verdict, LinkVerdict.recheck);
    });

    test('非 http 链接跳过不探', () async {
      expect(
        (await defaultDeadlinkProbe('magnet:?xt=urn:btih:abc')).verdict,
        LinkVerdict.skipped,
      );
    });

    test('异常分类：只有 DNS 解析不存在判死', () {
      expect(
        deadlinkVerdictForError(
          const SocketException('Failed host lookup'),
        ),
        LinkVerdict.deadCertain,
      );
      expect(
        deadlinkVerdictForError(
          const SocketException('Connection reset by peer'),
        ),
        LinkVerdict.recheck,
      );
      expect(
        deadlinkVerdictForError(TimeoutException('slow')),
        LinkVerdict.recheck,
      );
      expect(
        deadlinkVerdictForError(StateError('whatever')),
        LinkVerdict.recheck,
      );
    });
  });

  group('results 库：删除＋回补全程', () {
    test('只删确定死、磁力行保行、老域名豁免、回补读回同一作品', () async {
      final ok = server.url('/ok.m3u8');
      final gone = server.url('/gone');
      final gone410 = server.url('/gone410');
      final err = server.url('/err');
      const legacy =
          'https://v-proxy.imgcaches.cc/20260101/xyz/index.m3u8';
      final dbPath = await _resultsDb(dir, 'main.db', [
        // A：一死一活 → 删死行、活行留。
        {
          'fanhao': 'AAA-001',
          'title': '2026-01-01 AAA-001 片名A',
          'clean_title': '片名A',
          'video_url': gone,
        },
        {
          'fanhao': 'AAA-001',
          'title': '2026-01-01 AAA-001 片名A',
          'clean_title': '片名A',
          'video_url': ok,
        },
        // B：死线＋磁力 → 只清 video_url 保行；删后无播
        // 放线 → 回补一条活线。
        {
          'fanhao': 'BBB-002',
          'title': '2026-01-02 BBB-002 片名B',
          'clean_title': '片名B',
          'video_url': gone410,
          'magnet_list': '["magnet:?xt=urn:btih:bbb"]',
        },
        // C：500 待复检 → 一字不动、不是回补对象。
        {
          'fanhao': 'CCC-003',
          'title': '2026-01-03 CCC-003 片名C',
          'clean_title': '片名C',
          'video_url': err,
        },
        // D：who's 老域名 → 豁免不探不删。
        {
          'fanhao': 'DDD-004',
          'title': '2026-01-04 DDD-004 片名D',
          'clean_title': '片名D',
          'video_url': legacy,
        },
        // E：唯一线死 → 行删；回补候选探活不过 → 不落库。
        {
          'fanhao': 'EEE-005',
          'title': '2026-01-05 EEE-005 片名E',
          'clean_title': '片名E',
          'video_url': gone,
        },
        // F：同死链两行（验去重只探一次）→ 全删；无候选
        // → 补不到。
        {
          'fanhao': 'FFF-006',
          'title': '2026-01-06 FFF-006 片名F',
          'clean_title': '片名F',
          'video_url': gone,
        },
        {
          'fanhao': 'FFF-006',
          'title': '2026-01-06 FFF-006 片名F',
          'clean_title': '片名F',
          'video_url': gone,
        },
      ]);
      final beforeHash = await File(dbPath).readAsBytes();

      final prober = _FakeProber({
        ok: LinkVerdict.alive,
        gone: LinkVerdict.deadCertain,
        gone410: LinkVerdict.deadCertain,
        err: LinkVerdict.recheck,
      });
      final refill = _FakeRefillSource({
        'BBB-002': [RefillLine(url: ok, source: '假站甲')],
        'EEE-005': [RefillLine(url: gone, source: '假站乙')],
      });
      final report = await _service(
        prober: prober.call,
        refillSource: refill,
      ).run(dbPath);

      // 检测账：去重后共 5 条，其中 4 条真测
      // （gone/ok/gone410/err），老域名 1 条豁免且
      // 从没探过。
      expect(report.ok, isTrue);
      expect(report.totalLinks, 5);
      expect(report.alive, 1);
      expect(report.deadCertain, 2);
      expect(report.recheck, 1);
      expect(report.legacyExempt, 1);
      expect(prober.calls.where((u) => u == legacy), isEmpty);
      expect(prober.calls.where((u) => u == gone).length, 1);

      // 删除账：video_url 共处理 5 条（A 死行、B 清空、
      // E 行、F 两行），整行删 4（B 保行）。
      expect(report.deletedLinksByColumn, {'results.video_url': 5});
      expect(report.deletedRows, 4);

      // 回补账：待补 B/E/F 三部，补成 B 一部一条线，E
      // 候选探活不过、F 没候选 → 补不到 2。
      expect(report.refillTargets, 3);
      expect(report.refilledWorks, 1);
      expect(report.refilledLines, 1);
      expect(report.refillFailedWorks, 2);
      expect(report.refillBySource, {'假站甲': 1});
      expect(refill.asked, containsAll(['BBB-002', 'EEE-005', 'FFF-006']));

      // 备份生成且与原文件逐字节一致（整库回滚的凭据）。
      expect(report.backupPath, isNotNull);
      final backupBytes = await File(report.backupPath!).readAsBytes();
      expect(backupBytes, beforeHash);

      // 库内实况：剩 5 行（A 活行、B 磁力行、B 回补行、
      // C 行、D 行）。
      expect(await _count(dbPath, 'SELECT COUNT(*) FROM results'), 5);
      final bRows = await _query(
        dbPath,
        'SELECT video_url, magnet_list FROM results '
        "WHERE fanhao = 'BBB-002' ORDER BY id",
      );
      expect(bRows.length, 2);
      expect(bRows[0]['video_url'], '');
      expect(bRows[0]['magnet_list'], '["magnet:?xt=urn:btih:bbb"]');
      expect(bRows[1]['video_url'], ok);

      // 用适配器读回：作品还是 4 部（A/B/C/D），B 多了
      // 一条活线、没补出重复作品。
      final db = await FfiDatabase.open(dbPath);
      try {
        final fp = await ForeignDbFingerprint.read(db);
        final source = const CrawlerResultsAdapter().open(db, fp);
        expect(await source.count(), 4);
        final works = await source.page(offset: 0, limit: 50);
        final b = works.firstWhere((w) => w.code == 'BBB-002');
        expect(b.videoUrls, contains(ok));
      } finally {
        await db.close();
      }
    });

    test('全超时：零删除零回补、不备份不动库', () async {
      final dbPath = await _resultsDb(dir, 'timeout.db', [
        {
          'fanhao': 'GGG-007',
          'title': '2026-01-07 GGG-007 片名G',
          'clean_title': '片名G',
          'video_url': server.url('/slow'),
        },
        {
          'fanhao': 'HHH-008',
          'title': '2026-01-08 HHH-008 片名H',
          'clean_title': '片名H',
          'video_url': server.url('/err'),
        },
      ]);
      final before = await File(dbPath).readAsBytes();
      final prober = _FakeProber({}, fallback: LinkVerdict.recheck);
      final report = await _service(prober: prober.call).run(dbPath);
      expect(report.recheck, 2);
      expect(report.totalDeletedLinks, 0);
      expect(report.deletedRows, 0);
      expect(report.refillTargets, 0);
      expect(report.backupPath, isNull);
      expect(await File(dbPath).readAsBytes(), before);
    });

    test('取消在写入前：库一字未动', () async {
      final gone = server.url('/gone');
      final dbPath = await _resultsDb(dir, 'cancel.db', [
        {
          'fanhao': 'III-009',
          'title': '2026-01-09 III-009 片名I',
          'clean_title': '片名I',
          'video_url': gone,
        },
      ]);
      final before = await File(dbPath).readAsBytes();
      final prober = _FakeProber({gone: LinkVerdict.deadCertain});
      final report = await _service(prober: prober.call).run(
        dbPath,
        isCancelled: () => true,
      );
      expect(report.cancelled, isTrue);
      expect(report.backupPath, isNull);
      expect(await File(dbPath).readAsBytes(), before);
    });
  });

  group('丽影库：按段删、删空删行、回填播放串', () {
    test('死段剔除保活段、全死行删、回补回填', () async {
      final ok = server.url('/ok.m3u8');
      final gone = server.url('/gone');
      final dbPath = await _liyingDb(dir, 'liying.db', [
        {
          'vod_id': 'jjj-010',
          'vod_name': '片名J',
          'vod_play_url': '第1集\$$gone#第2集\$$ok',
        },
        {
          'vod_id': 'kkk-011',
          'vod_name': '片名K',
          'vod_play_url': '正片\$$gone',
        },
        {
          'vod_id': 'lll-012',
          'vod_name': '片名L',
          'vod_play_url': '正片\$$gone',
        },
      ]);
      final prober = _FakeProber({
        ok: LinkVerdict.alive,
        gone: LinkVerdict.deadCertain,
      });
      final refill = _FakeRefillSource({
        'kkk-011': [RefillLine(url: ok, source: '假站甲')],
      });
      final report = await _service(
        prober: prober.call,
        refillSource: refill,
      ).run(dbPath);
      expect(report.ok, isTrue);
      // J 剔 1 段、K/L 各整行处理：链接账 3，删行 1
      // （L 无回补消失；K 被回补接住不算删行）。
      expect(report.deletedLinksByColumn, {'videos.vod_play_url': 3});
      expect(report.deletedRows, 1);
      expect(report.refillTargets, 2);
      expect(report.refilledWorks, 1);

      final rows = await _query(
        dbPath,
        'SELECT vod_id, vod_play_url FROM videos ORDER BY vod_id',
      );
      expect(rows.length, 2);
      expect(rows[0]['vod_play_url'], '第2集\$$ok');
      expect(rows[1]['vod_id'], 'kkk-011');
      expect(rows[1]['vod_play_url'], '正片\$$ok');
    });
  });

  group('自家库：地址表删行、回补进地址表', () {
    test('死地址删行、兜底列清死链、作品行永不删', () async {
      final ok = server.url('/ok.m3u8');
      final gone = server.url('/gone');
      final dbPath = await _ownDb(
        dir,
        'own.db',
        videos: [
          {
            'vod_id': 'MMM-013',
            'title': '片名M',
            'm3u8_url': gone,
            'vod_play_url': '正片\$$ok',
          },
          {
            'vod_id': 'NNN-014',
            'title': '片名N',
            'm3u8_url': '',
            'vod_play_url': '',
          },
        ],
        playUrls: [
          {'vod_id': 'MMM-013', 'play_url': gone, 'play_from': '线一'},
          {'vod_id': 'MMM-013', 'play_url': ok, 'play_from': '线二'},
          {'vod_id': 'NNN-014', 'play_url': gone, 'play_from': '线一'},
        ],
      );
      final prober = _FakeProber({
        ok: LinkVerdict.alive,
        gone: LinkVerdict.deadCertain,
      });
      final refill = _FakeRefillSource({
        'NNN-014': [RefillLine(url: ok, source: '假站丙')],
      });
      final report = await _service(
        prober: prober.call,
        refillSource: refill,
      ).run(dbPath);
      expect(report.ok, isTrue);
      expect(report.deletedRows, 0);
      expect(report.deletedLinksByColumn['video_play_urls.play_url'], 2);
      expect(report.deletedLinksByColumn['videos.m3u8_url'], 1);
      expect(report.refilledWorks, 1);
      // 作品行都在；地址表剩 M 的活线＋N 的回补线。
      expect(await _count(dbPath, 'SELECT COUNT(*) FROM videos'), 2);
      final urls = await _query(
        dbPath,
        'SELECT vod_id, play_url FROM video_play_urls ORDER BY vod_id',
      );
      expect(urls.length, 2);
      expect(urls[0]['play_url'], ok);
      expect(urls[1]['vod_id'], 'NNN-014');
      expect(urls[1]['play_url'], ok);
      final m = await _query(
        dbPath,
        "SELECT m3u8_url FROM videos WHERE vod_id = 'MMM-013'",
      );
      expect(m.first['m3u8_url'], '');
    });
  });

  group('认不出的库与结果落盘', () {
    test('无表库：中文报告说清认不出、不动库', () async {
      final dbPath = path.join(dir.path, 'unknown.db');
      final db = await FfiDatabase.open(dbPath);
      await db.execute('CREATE TABLE something (a TEXT)');
      await db.close();
      final prober = _FakeProber({});
      final report = await _service(prober: prober.call).run(dbPath);
      expect(report.errorText, contains('不支持'));
      expect(report.backupPath, isNull);
      expect(prober.calls, isEmpty);
    });

    test('检测结果存取往返一致', () async {
      final store = DeadlinkCheckStore(
        directoryResolver: () async => dir,
      );
      final report = DeadlinkReport(
        dbPath: '/x/y.db',
        atMs: 123456789,
        formatName: '爬虫成果库',
        totalWorks: 3,
        totalLinks: 2,
        alive: 1,
        deadCertain: 1,
        recheck: 0,
        legacyExempt: 0,
        skippedNonHttp: 1,
        deletedLinksByColumn: const {'results.video_url': 1},
        deletedRows: 1,
        refillTargets: 1,
        refilledWorks: 1,
        refillFailedWorks: 0,
        refilledLines: 1,
        refillBySource: const {'假站甲': 1},
        backupPath: '/x/y.db.bak',
        cancelled: false,
      );
      await store.save(report);
      final back = await store.read('/x/y.db');
      expect(back, isNotNull);
      expect(back!.totalWorks, 3);
      expect(back.deletedLinksByColumn, {'results.video_url': 1});
      expect(back.refillBySource, {'假站甲': 1});
      expect(back.summaryZh, report.summaryZh);
    });
  });
}
