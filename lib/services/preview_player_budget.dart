import 'package:flutter/foundation.dart';

/// 同屏预览播放器共享预算：首页 hero + 胶片轮播 + 列表封面预览
/// 合并计，总上限 [maxTotal]。
///
/// 名额口径（2026-12-09 录屏定根后改）：旧口径总上限 3 且
/// hero/胶片优先、封面用剩余——影视区胶片带 pinned 常驻屏上
/// 且能占满 3 个，封面名额恒为 0，站点网格封面永远不播。
/// 新口径总上限 4（只比旧口径多 1 个静音小窗播放器），且给
/// 封面预览预留 [coverReserve] 个名额：胶片带最多占
/// maxTotal-hero-coverReserve，网格封面始终有得播。
class PreviewPlayerBudget {
  PreviewPlayerBudget._();
  static final PreviewPlayerBudget instance = PreviewPlayerBudget._();

  static const int maxTotal = 4;

  /// 给列表封面预览预留的名额，胶片带不许占。
  static const int coverReserve = 2;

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

  /// 封面预览可用名额：总上限扣 hero 与胶片带在播。
  /// 胶片带守 [filmStripCap] 时恒 ≥[coverReserve]（hero 在播
  /// 时 strip 上限同步收紧，预留不被挤）。
  int get coverCap {
    final cap = maxTotal - heroActive.value - filmStripActive.value;
    return cap < 0 ? 0 : cap;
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
