import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'drama_site_content.dart';

/// 站内条目「目录 / 详情」缓存（进程内短缓存 + 落盘长缓存）。
///
/// 为什么需要：书架、收藏、历史点开一本站内条目时，页面要拿到选集
/// 列表才能跳转（[openDramaSitePlayback] 的 chapters）。以前每次都
/// 现打一次上游 detail —— 小说站是整本书的章节表，几百 KB，慢站要
/// 几秒；用户点一下「感觉卡住了」就是这一步。
///
/// 两层：
/// - 进程内 `_ready`：3 分钟。[resolve] 命中就直接复用，同键并发合并成
///   一次请求。点开→退回→再点开这种来回，完全不碰网络。
/// - 落盘 `_disk`：7 天。每次成功取到的目录顺手写进 App 支持目录下的
///   `drama_catalog_cache.json`（只存开页必需字段，几百 KB 以内）。
///   冷启动后第一次点开书架条目靠它**同步命中**（[peek]），页面立即可开，
///   上游刷新改到后台（[revalidate]）；否则冷启动后第一次点开又要干等
///   一次整本章节表 —— 用户说的「书架保存的打开还是慢」大半是这一下。
class DramaSiteDetailCache {
  static const timeToLive = Duration(minutes: 3);
  static const capacity = 24;

  /// 落盘目录的有效期。
  static const diskTimeToLive = Duration(days: 7);

  /// 落盘最多留几本（按最近使用）。
  static const diskCapacity = 12;

  static const _fileName = 'drama_catalog_cache.json';

  static final DramaSiteDetailCache instance = DramaSiteDetailCache._();

  /// 仅测试用：隔离实例（自己的表 + 自己的时钟 + 可换存储）。
  /// 测试默认不碰磁盘（拿不到 path_provider），要测落盘就传 [store]。
  factory DramaSiteDetailCache.forTest({
    required Duration Function() now,
    DramaCatalogDiskStore? store,
  }) => DramaSiteDetailCache._(now: now, store: store ?? _NoopDiskStore());

  DramaSiteDetailCache._({Duration Function()? now, DramaCatalogDiskStore? store})
    : _now = now ?? _monotonicClock(),
      _store = store;

  final Duration Function() _now;
  final DramaCatalogDiskStore? _store;
  final _ready = <String, _DetailEntry>{};
  final _pending = <String, Future<DramaSiteDetail>>{};
  final _disk = <String, _DiskEntry>{};
  Future<void>? _hydrating;
  Timer? _flushTimer;

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static String keyFor({required String siteId, required String seriesId}) =>
      '$siteId|$seriesId';

  DramaCatalogDiskStore get _diskStore => _store ?? _FileDiskStore.instance;

  /// 冷启动把上次的目录读回内存。重复调用只读一次。
  Future<void> hydrate() {
    final running = _hydrating;
    if (running != null) return running;
    final future = _load();
    _hydrating = future;
    return future;
  }

  Future<void> _load() async {
    try {
      final raw = await _diskStore.read(_fileName);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final items = decoded['items'];
      if (items is! Map) return;
      final now = DateTime.now();
      for (final entry in items.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final at = DateTime.tryParse(value['at']?.toString() ?? '');
        if (at == null) continue;
        if (now.difference(at) > diskTimeToLive) continue;
        final detail = _decodeDetail(value);
        if (detail == null || detail.episodes.isEmpty) continue;
        _disk[entry.key.toString()] = _DiskEntry(at, detail);
      }
      _trimDisk();
    } catch (_) {
      // 缓存文件坏了就当没有：清掉，别让点开永远卡在读盘异常上。
      _disk.clear();
    }
  }

  /// 同步取上次落盘的目录（可能过期为空）。返回非空时调用方可以直接开
  /// 页，不用等上游。
  DramaSiteDetail? peek({required String siteId, required String seriesId}) {
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    final fresh = _ready.remove(key);
    if (fresh != null) {
      if (_fresh(fresh)) {
        _ready[key] = fresh;
        return fresh.detail;
      }
    }
    final disk = _disk.remove(key);
    if (disk == null) return null;
    if (DateTime.now().difference(disk.at) > diskTimeToLive) return null;
    // 取出来算一次「最近使用」，写回时排在最前面。
    _disk[key] = _DiskEntry(DateTime.now(), disk.detail);
    return disk.detail;
  }

  Future<DramaSiteDetail> resolve({
    required String siteId,
    required String seriesId,
    required Future<DramaSiteDetail> Function() loader,
  }) {
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    _ready.removeWhere((_, entry) => !_fresh(entry));
    final ready = _ready.remove(key);
    if (ready != null) {
      _ready[key] = ready;
      return Future.value(ready.detail);
    }
    final pending = _pending[key];
    if (pending != null) return pending;
    final started = _now();
    late final Future<DramaSiteDetail> future;
    future = Future.sync(loader).then(
      (detail) {
        if (identical(_pending[key], future)) {
          _pending.remove(key);
          if (_freshEntry(started)) {
            _ready[key] = _DetailEntry(started, detail);
            while (_ready.length > capacity) {
              _ready.remove(_ready.keys.first);
            }
          }
          _remember(siteId: siteId, seriesId: seriesId, detail: detail);
        }
        return detail;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_pending[key], future)) _pending.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _pending[key] = future;
    return future;
  }

  /// 后台刷新：页面已经按落盘目录打开了，这里静默打一次上游，成功就
  /// 更新两个缓存（下次点开拿到的是新章节表）。失败不管，旧目录继续用。
  void revalidate({
    required String siteId,
    required String seriesId,
    required Future<DramaSiteDetail> Function() loader,
  }) {
    final started = _now();
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    if (_pending[key] != null) return;
    late final Future<DramaSiteDetail> future;
    future = Future.sync(loader).then(
      (detail) {
        if (identical(_pending[key], future)) _pending.remove(key);
        if (detail.episodes.isEmpty) return detail;
        if (_freshEntry(started)) {
          _ready[key] = _DetailEntry(started, detail);
          while (_ready.length > capacity) {
            _ready.remove(_ready.keys.first);
          }
        }
        _remember(siteId: siteId, seriesId: seriesId, detail: detail);
        return detail;
      },
    ).catchError((Object _) => DramaSiteDetail(
          id: seriesId,
          title: '',
          cover: '',
          episodes: const [],
        ));
    _pending[key] = future;
  }

  /// 后台暖缓存：目录已经拿到（例如详情页传进来的 episodes）时顺手存一份，
  /// 下次从书架点开就不用再打上游。
  void put({
    required String siteId,
    required String seriesId,
    required DramaSiteDetail detail,
  }) {
    _ready[keyFor(siteId: siteId, seriesId: seriesId)] = _DetailEntry(
      _now(),
      detail,
    );
    while (_ready.length > capacity) {
      _ready.remove(_ready.keys.first);
    }
    _remember(siteId: siteId, seriesId: seriesId, detail: detail);
  }

  void invalidate({required String siteId, required String seriesId}) {
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    _ready.remove(key);
    _pending.remove(key);
    _disk.remove(key);
    _scheduleFlush();
  }

  void clear() {
    _ready.clear();
    _pending.clear();
    _disk.clear();
    _scheduleFlush();
  }

  void _remember({
    required String siteId,
    required String seriesId,
    required DramaSiteDetail detail,
  }) {
    if (detail.episodes.isEmpty) return;
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    _disk.remove(key);
    _disk[key] = _DiskEntry(DateTime.now(), detail);
    _trimDisk();
    _scheduleFlush();
  }

  void _trimDisk() {
    while (_disk.length > diskCapacity) {
      _disk.remove(_disk.keys.first);
    }
  }

  /// 写盘节流：目录一次就是几十到几百 KB，连着点开几本不该连写几次。
  void _scheduleFlush() {
    if (_flushTimer?.isActive ?? false) return;
    _flushTimer = Timer(const Duration(seconds: 3), () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  /// 立刻写盘（退出前 / 测试里调）。
  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    try {
      final items = <String, Object?>{};
      for (final entry in _disk.entries) {
        items[entry.key] = _encodeDetail(entry.value.at, entry.value.detail);
      }
      await _diskStore.write(
        _fileName,
        jsonEncode({'v': 1, 'items': items}),
      );
    } catch (_) {
      // 写不进就算了：落盘只是提速，不影响功能。
    }
  }

  bool _fresh(_DetailEntry entry) => _freshEntry(entry.started);

  bool _freshEntry(Duration started) => _now() - started < timeToLive;
}

Map<String, Object?> _encodeDetail(DateTime at, DramaSiteDetail detail) => {
  'at': at.toIso8601String(),
  'title': detail.title,
  'cover': detail.cover,
  'synopsis': detail.synopsis,
  'episodes': [
    for (final episode in detail.episodes) [episode.videoId, episode.title],
  ],
};

DramaSiteDetail? _decodeDetail(Map<dynamic, dynamic> value) {
  final rawEpisodes = value['episodes'];
  if (rawEpisodes is! List) return null;
  final episodes = <DramaSiteEpisode>[];
  for (final item in rawEpisodes) {
    if (item is! List || item.length < 2) continue;
    episodes.add(
      DramaSiteEpisode(
        videoId: item[0]?.toString() ?? '',
        title: item[1]?.toString() ?? '',
      ),
    );
  }
  return DramaSiteDetail(
    id: value['id']?.toString() ?? '',
    title: value['title']?.toString() ?? '',
    cover: value['cover']?.toString() ?? '',
    synopsis: value['synopsis']?.toString() ?? '',
    episodes: episodes,
  );
}

/// 目录落盘存储（测试可替换）。
abstract class DramaCatalogDiskStore {
  Future<String?> read(String name);

  Future<void> write(String name, String content);
}

/// 测试用：不落盘。
class _NoopDiskStore implements DramaCatalogDiskStore {
  @override
  Future<String?> read(String name) async => null;

  @override
  Future<void> write(String name, String content) async {}
}

class _FileDiskStore implements DramaCatalogDiskStore {
  static final _FileDiskStore instance = _FileDiskStore();

  @override
  Future<String?> read(String name) async {
    final file = await _file(name);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(String name, String content) async {
    final file = await _file(name);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(content, flush: false);
  }

  Future<File> _file(String name) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$name');
  }
}

class _DetailEntry {
  const _DetailEntry(this.started, this.detail);

  final Duration started;
  final DramaSiteDetail detail;
}

class _DiskEntry {
  const _DiskEntry(this.at, this.detail);

  final DateTime at;
  final DramaSiteDetail detail;
}
