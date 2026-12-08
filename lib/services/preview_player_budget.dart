import 'package:flutter/foundation.dart';

/// 同屏预览播放器共享预算：胶片轮播 + 首页 hero 合并计，
/// 总上限 [maxTotal]，hero 优先占 1 个，胶片带用剩下的。
class PreviewPlayerBudget {
  PreviewPlayerBudget._();
  static final PreviewPlayerBudget instance = PreviewPlayerBudget._();

  static const int maxTotal = 3;

  /// hero 当前是否占着一个预览名额（0/1）。
  final ValueNotifier<int> heroActive = ValueNotifier<int>(0);

  int get filmStripCap => maxTotal - heroActive.value;

  void setHeroActive(bool active) {
    final value = active ? 1 : 0;
    if (heroActive.value != value) heroActive.value = value;
  }

  @visibleForTesting
  void resetForTest() => heroActive.value = 0;
}
