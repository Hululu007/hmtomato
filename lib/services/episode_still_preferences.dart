import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「详情页选集显示剧照」的持久化开关。
///
/// 默认开：影视站详情页的选集改成 16:9 剧照瓦片（照 tvbox-silicon 的
/// `TMDBEpisodeTile`——集自带图 → 刮削到的该集剧照 → 本片剧照池按集号
/// 轮流）。图多了更吃流量与内存，所以在「设置 → 外观」留一个开关，关掉
/// 就回到原来的集名小格；短剧与小说/漫画详情页不受影响（它们本来就没有
/// 每集剧照，选集是章节名）。
class EpisodeStillPreferences {
  EpisodeStillPreferences._();

  static final EpisodeStillPreferences instance = EpisodeStillPreferences._();

  static const String key = 'series_detail_episode_stills';

  /// 未写过时按「开」：用户要的就是详情页有图。
  static const bool defaultValue = true;

  final ValueNotifier<bool> showStills = ValueNotifier<bool>(defaultValue);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      showStills.value = sp.getBool(key) ?? defaultValue;
    } catch (_) {
      // 偏好读不出来就用默认值，不让详情页因此报错。
    }
  }

  /// 只为测试存在：`_loaded` 是进程级一次性守卫。
  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    showStills.value = defaultValue;
  }

  Future<void> setShowStills(bool value) async {
    showStills.value = value;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(key, value);
    } catch (_) {
      // 本次会话内仍然生效，只是没落盘。
    }
  }
}
