// 12.92 换域名落盘校验（2026-12-12 用户报障「换域名总是不
// 成功没有自动保存下来」）：真 SQLite 临时库文件（丽影族
// videos 六列形状，含 vod_pic/vod_play_url 老域名行）跑真
// 引擎分批换域名，关库后重开文件校验老域名残留 0、新域名
// 在文件里；只读文件诚实报错不假报成功。
// 真库假件同 actress_deadlink_purge_test：dart:ffi 直连
// libsqlite3 实现 Database，sqflite 工厂 invoke 转发到它。
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

import 'package:fqapp/actress/actress_db_link_rewrite.dart';
import 'package:fqapp/actress/link_swap_memory.dart';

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

/// sqflite 工厂 invoke → FFI 真库转发：openDatabase 按路径
/// 开真文件，query/update/execute 落到对应连接。
class _FfiFactoryBackend {
  final _dbs = <int, FfiDatabase>{};
  var _nextId = 1;

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        final dbPath = args['path'] as String;
        final db = await FfiDatabase.open(dbPath);
        final id = _nextId++;
        _dbs[id] = db;
        return id;
      case 'closeDatabase':
        final id = (args['id'] as num?)?.toInt();
        final db = _dbs.remove(id);
        await db?.close();
        return null;
      case 'query':
        final db = _dbs[(args['id'] as num).toInt()]!;
        return db.rawQuery(
          args['sql'] as String,
          (args['arguments'] as List?)?.cast<Object?>(),
        );
      case 'update':
        final db = _dbs[(args['id'] as num).toInt()]!;
        return db.rawUpdate(
          args['sql'] as String,
          (args['arguments'] as List?)?.cast<Object?>(),
        );
      case 'insert':
        final db = _dbs[(args['id'] as num).toInt()]!;
        return db.rawInsert(
          args['sql'] as String,
          (args['arguments'] as List?)?.cast<Object?>(),
        );
      case 'execute':
        final db = _dbs[(args['id'] as num).toInt()]!;
        await db.execute(
          args['sql'] as String,
          (args['arguments'] as List?)?.cast<Object?>(),
        );
        return null;
      case 'batch':
        return const [];
      case 'getDatabasesPath':
        return Directory.systemTemp.path;
      case 'databaseExists':
        return File(args['path'] as String).existsSync();
      case 'deleteDatabase':
        final f = File(args['path'] as String);
        if (f.existsSync()) f.deleteSync();
        return null;
      default:
        return null;
    }
  }
}

void main() {
  late Directory dir;
  late Directory memoryDir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('link_swap_realfile_');
    memoryDir = await Directory.systemTemp.createTemp('link_swap_mem_');
    final backend = _FfiFactoryBackend();
    databaseFactory = buildDatabaseFactory(invokeMethod: backend.invoke);
    LinkSwapMemory.instance = LinkSwapMemory(
      directoryResolver: () async => memoryDir,
    );
  });

  tearDown(() async {
    databaseFactory = null;
    LinkSwapMemory.instance = LinkSwapMemory();
    if (await dir.exists()) await dir.delete(recursive: true);
    if (await memoryDir.exists()) await memoryDir.delete(recursive: true);
  });

  Future<String> makeLiyingDb(String name, int rows) async {
    final dbPath = path.join(dir.path, name);
    final db = await FfiDatabase.open(dbPath);
    await db.execute(
      'CREATE TABLE videos (vod_id TEXT, vod_name TEXT, '
      'vod_pic TEXT, vod_remarks TEXT, type_name TEXT, '
      'vod_play_url TEXT)',
    );
    for (var i = 1; i <= rows; i++) {
      await db.rawInsert('INSERT INTO videos VALUES (?, ?, ?, ?, ?, ?)', [
        'CODE-$i',
        'CODE-$i 标题$i',
        'https://v-proxy.imgcaches.cc/pic/$i.jpg',
        'HD高清',
        '综合合集',
        'https://v-proxy.imgcaches.cc/v/$i.m3u8',
      ]);
    }
    await db.close();
    return dbPath;
  }

  test('真库文件换域名落盘：关库重开老域名残留 0', () async {
    final dbPath = await makeLiyingDb('东岛影集.db', 300);
    final progress = <(int, int)>[];
    final outcome = await const ActressDbLinkRewriter().swapWhosLegacyHost(
      dbPath: dbPath,
      newHostInput: 'v.hersav.me',
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(outcome.succeeded, isTrue);
    expect(outcome.residualRows, 0);
    expect(outcome.totalChanged, 600);
    expect(progress.last, (600, 600));
    expect(File(outcome.backupPath!).existsSync(), isTrue);

    // 重开文件独立校验（不信引擎自报）。
    final db = await FfiDatabase.open(dbPath);
    final legacy = await db.rawQuery(
      "SELECT COUNT(*) AS n FROM videos "
      "WHERE vod_pic LIKE '%v-proxy.imgcaches.cc%' "
      "OR vod_play_url LIKE '%v-proxy.imgcaches.cc%'",
    );
    expect(legacy.first['n'], 0);
    final fresh = await db.rawQuery(
      "SELECT COUNT(*) AS n FROM videos "
      "WHERE vod_pic LIKE '%v.hersav.me%' "
      "AND vod_play_url LIKE '%v.hersav.me%'",
    );
    expect(fresh.first['n'], 300);
    await db.close();

    // 文件字节层也不再有老域名（卸载重装拷走的就是这份）。
    final bytes = await File(dbPath).readAsBytes();
    expect(
      String.fromCharCodes(bytes).contains('v-proxy.imgcaches.cc'),
      isFalse,
    );
  });

  test('只读文件换域名诚实报错，不假报成功', () async {
    // root 能无视只读位写文件，沙箱里模拟不了只读。
    final uid = await Process.run('id', ['-u']);
    if (uid.stdout.toString().trim() == '0') {
      markTestSkipped('root 环境无法模拟只读文件');
      return;
    }
    final dbPath = await makeLiyingDb('readonly.db', 5);
    await Process.run('chmod', ['444', dbPath]);
    addTearDown(() => Process.run('chmod', ['644', dbPath]));
    await expectLater(
      const ActressDbLinkRewriter().swapWhosLegacyHost(
        dbPath: dbPath,
        newHostInput: 'v.hersav.me',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('写不进去'),
        ),
      ),
    );
  });
}
