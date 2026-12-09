import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'app_log.dart';
import 'encrypted_hive.dart';
import 'follow_stats.dart';

/// 观影统计本地存储：删除墓碑（180 天 / 1200 条，见 [WatchTombstones]）。
///
/// 与 [ShelfStore] 同口径：加密箱打不开不挡启动，本会话降级为空墓碑；
/// 统计失败绝不能挡删除本身，调用方（LibraryStore 删除入口）已包 try/catch，
/// 本类方法自身也不抛错。
class WatchStatsStore {
  WatchStatsStore._();

  static final WatchStatsStore instance = WatchStatsStore._();

  static const boxName = 'watch_stats';
  static const _tombstoneKey = 'watch_tombstones_v1';

  Box<dynamic>? _box;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  ValueListenable<int> get listenable => _revision;

  bool get isReady => _openBox != null;
  bool _initDegraded = false;
  bool get initDegraded => _initDegraded;

  Box<dynamic>? get _openBox {
    final box = _box;
    return box != null && box.isOpen ? box : null;
  }

  Future<void> init() async {
    if (_openBox != null && !_initDegraded) return;
    if (_initDegraded) {
      try {
        await _box?.close();
      } catch (_) {}
      _box = null;
      _initDegraded = false;
    }
    try {
      _box = await EncryptedHive.openBox<dynamic>(Hive, boxName);
    } catch (error, stack) {
      AppLog.e(
        'startup',
        '观影统计初始化失败，本会话降级为空墓碑（真数据未动，下次启动重试）',
        error: error,
        stack: stack,
      );
      _initDegraded = true;
      final dir = await EncryptedHive.degradedFallbackDir(segment: 'watchstats');
      _box = await Hive.openBox<dynamic>(boxName, path: dir.path);
    }
    try {
      final tombstones = _readTombstones();
      if (tombstones.prune(DateTime.now()) > 0) {
        await _box?.put(_tombstoneKey, tombstones.toMap());
      }
    } catch (_) {}
    _revision.value++;
  }

  WatchTombstones _readTombstones() {
    final raw = _openBox?.get(_tombstoneKey);
    if (raw is! Map) return WatchTombstones();
    return WatchTombstones.fromMap(raw);
  }

  WatchTombstones tombstones() => _readTombstones();

  bool isDeleted(String id, {DateTime? now}) =>
      _readTombstones().contains(id, now ?? DateTime.now());

  /// 用户删掉一条观影记录时记墓碑（防同步/重导复活）。不抛错。
  Future<void> recordDeleted(String id, {DateTime? now}) async {
    final box = _openBox;
    if (box == null || id.isEmpty) return;
    try {
      final tombstones = _readTombstones();
      tombstones.record(id, now ?? DateTime.now());
      await box.put(_tombstoneKey, tombstones.toMap());
      _revision.value++;
    } catch (_) {}
  }

  Future<void> recordDeletedAll(
    Iterable<String> ids, {
    DateTime? now,
  }) async {
    final box = _openBox;
    if (box == null) return;
    try {
      final at = now ?? DateTime.now();
      final tombstones = _readTombstones();
      for (final id in ids) {
        tombstones.record(id, at);
      }
      await box.put(_tombstoneKey, tombstones.toMap());
      _revision.value++;
    } catch (_) {}
  }
}
