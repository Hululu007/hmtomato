import 'dart:async';

import 'drama_site_content.dart';

/// 站内条目「目录 / 详情」的进程内短缓存。
///
/// 为什么需要：书架、收藏、历史点开一本站内条目时，页面要拿到选集
/// 列表才能跳转（[openDramaSitePlayback] 的 chapters）。以前每次都
/// 现打一次上游 detail —— 小说站是整本书的章节表，几百 KB，慢站要
/// 几秒；用户点一下「感觉卡住了」就是这一步。同一本书在几分钟内被
/// 反复点开（退出再进、切源再回来）时，这份缓存直接省掉整次请求。
///
/// 口径与 [DramaPlaySourceCache] 一致：只缓存成功结果、过期即失效、
/// 同键并发请求合并成一次、容量按最近使用淘汰。
class DramaSiteDetailCache {
  static const timeToLive = Duration(minutes: 3);
  static const capacity = 24;

  static final DramaSiteDetailCache instance = DramaSiteDetailCache._();

  /// 仅测试用：隔离实例（自己的表 + 自己的时钟）。
  factory DramaSiteDetailCache.forTest({
    required Duration Function() now,
  }) => DramaSiteDetailCache._(now: now);

  DramaSiteDetailCache._({Duration Function()? now})
    : _now = now ?? _monotonicClock();

  final Duration Function() _now;
  final _ready = <String, _DetailEntry>{};
  final _pending = <String, Future<DramaSiteDetail>>{};

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static String keyFor({required String siteId, required String seriesId}) =>
      '$siteId|$seriesId';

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
  }

  void invalidate({required String siteId, required String seriesId}) {
    final key = keyFor(siteId: siteId, seriesId: seriesId);
    _ready.remove(key);
    _pending.remove(key);
  }

  void clear() {
    _ready.clear();
    _pending.clear();
  }

  bool _fresh(_DetailEntry entry) => _freshEntry(entry.started);

  bool _freshEntry(Duration started) => _now() - started < timeToLive;
}

class _DetailEntry {
  const _DetailEntry(this.started, this.detail);

  final Duration started;
  final DramaSiteDetail detail;
}
