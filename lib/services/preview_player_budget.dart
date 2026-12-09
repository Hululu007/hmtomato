import 'package:flutter/foundation.dart';

/// 同屏预览播放器共享预算：首页 hero + 胶片轮播 + 列表封面预览
/// 合并计，总上限 [maxTotal]。
///
/// 名额口径（2026-12-09 用户令）：列表封面预览一次播 6 部，
/// 往上滑播下面几部、前面滚出的自动停（协调器按可见比例
/// 挑选，滚出即收回名额）。hero/胶片带名额并入总封顶
/// [maxTotal]=8：hero 1 + 胶片带 ≤2 + 封面 6，封面预留
/// [coverReserve]=6 不许被胶片带挤占——胶片带 pinned 常驻
/// 时网格封面仍恒有 6 个；hero 在播时胶片带收紧到 1，
/// 总并发不超 8 防卡顿发热。弱网降级不变（停留门槛+
/// 失败冷却在协调器层）。
class PreviewPlayerBudget {
  PreviewPlayerBudget._();
  static final PreviewPlayerBudget instance = PreviewPlayerBudget._();

  static const int maxTotal = 8;

  /// 给列表封面预览预留的名额，胶片带不许占。
  static const int coverReserve = 6;

  /// 列表封面预览同屏并发上限：一次播 6 部，多了不播
  /// （hero/胶片不在播时也不许封面自己占满总封顶）。
  static const int coverMax = 6;

  /// hero 当前是否占着一个预览名额（0/1）。
  final ValueNotifier<int> heroActive = ValueNotifier<int>(0);

  /// 胶片带当前在播总数（各带按实例聚合上报，封面据此让名额）。
  final ValueNotifier<int> filmStripActive = ValueNotifier<int>(0);

  final _stripCounts = <Object, int>{};
  static final _defaultStripKey = Object();

  /// 单条胶片带可占上限（已扣 hero 与封面预留）。
  int get filmStripCap {
    final cap = maxTotal - heroActive.value - coverReserve;
    return cap < 0 ? 0 : cap;
  }

  /// 指定胶片带实例还可占多少：多条带（影视/演员库/短剧各一条，
  /// IndexedStack 下同时挂载）共享同一上限，不许各占一份把
  /// 封面预留挤掉。旧实现各带上报互相覆盖，总数失真。
  int filmStripCapFor(Object key) {
    final others = filmStripActive.value - (_stripCounts[key] ?? 0);
    final cap = filmStripCap - others;
    return cap < 0 ? 0 : cap;
  }

  /// 封面预览可用名额：总上限扣 hero 与胶片带在播，再封顶
  /// [coverMax]。胶片带守 [filmStripCap] 时恒为 [coverReserve]
  /// （hero 在播时 strip 上限同步收紧，预留不被挤）。
  int get coverCap {
    final cap = maxTotal - heroActive.value - filmStripActive.value;
    if (cap < 0) return 0;
    return cap > coverMax ? coverMax : cap;
  }

  void setHeroActive(bool active) {
    final value = active ? 1 : 0;
    if (heroActive.value != value) heroActive.value = value;
  }

  void setFilmStripActive(int count) =>
      setFilmStripActiveFor(_defaultStripKey, count);

  void setFilmStripActiveFor(Object key, int count) {
    if (count <= 0) {
      _stripCounts.remove(key);
    } else {
      _stripCounts[key] = count;
    }
    final total = _stripCounts.values.fold(0, (a, b) => a + b);
    if (filmStripActive.value != total) filmStripActive.value = total;
  }

  @visibleForTesting
  void resetForTest() {
    heroActive.value = 0;
    _stripCounts.clear();
    filmStripActive.value = 0;
  }
}
