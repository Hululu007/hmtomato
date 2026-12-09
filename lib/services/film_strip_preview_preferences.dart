import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放预览总开关（设置页「播放预览」，2026-12-09 用户令；
/// 原「胶片轮播预览」同键扩口径，持久化值不丢）。
///
/// 默认开：列表封面卡内预览、胶片带预览、首页轮播预览现行口径。
/// 关：三面全部不自动预览只显示封面（在播即时停、不取流），
/// 版式位置保持，用户仍能点卡进详情。切换即时生效+持久化。
class FilmStripPreviewPreferences {
  FilmStripPreviewPreferences._();

  static final FilmStripPreviewPreferences instance =
      FilmStripPreviewPreferences._();

  static const _key = 'film_strip_preview_enabled';

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  bool _loaded = false;

  /// 偏好读完才算数：读盘前不预览，避免关了开关还闪播一轮。
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      enabled.value = sp.getBool(_key) ?? true;
    } catch (_) {
      // 偏好读坏按默认开，不挡胶片带。
    }
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    enabled.value = true;
  }

  Future<void> set(bool value) async {
    enabled.value = value;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_key, value);
    } catch (_) {
      // 本会话值已生效，仅持久化失败。
    }
  }
}
