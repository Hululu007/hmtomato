// 女优库连接 PRAGMA 口径（2026-12-06 按需化批）：mmap 由
// 256MB 降到 64MB、页缓存两条开库路统一 16MiB。用录制型假
// Database 只验发出的 PRAGMA 串，不开真库（本机无
// sqflite_common_ffi）；查询性能对数见批次报告的基准台。
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:fqapp/actress/actress_database.dart';

class _RecordingDb implements Database {
  final executed = <String>[];

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    executed.add(sql);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('applyActressDbReadPragmas：mmap 64MB＋页缓存 -16384', () async {
    final db = _RecordingDb();
    await applyActressDbReadPragmas(db);
    expect(db.executed, [
      'PRAGMA query_only = ON',
      'PRAGMA cache_size = -16384',
      'PRAGMA mmap_size = 67108864',
      'PRAGMA temp_store = MEMORY',
    ]);
  });

  test('applyReadSpeedPragmas：与读库 PRAGMA 组同一口径', () async {
    final db = _RecordingDb();
    await SqfliteActressDatabase.applyReadSpeedPragmas(db);
    expect(db.executed, [
      'PRAGMA cache_size = -16384',
      'PRAGMA mmap_size = 67108864',
      'PRAGMA temp_store = MEMORY',
    ]);
  });

  test('常量口径：mmap 64MB、页缓存 16MiB', () {
    expect(actressDbMmapSizeBytes, 64 * 1024 * 1024);
    expect(actressDbCacheSizePages, -16384);
  });
}
