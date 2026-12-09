/// 片单落盘（本地分类 + 站点同步状态），SharedPreferences 单键 JSON。
/// 模型与同步引擎在 playlist_sync.dart；本文件只管存取，
/// 读盘失败回空库不挡界面（与 PlayerPreferences 同口径）。
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playlist_sync.dart';

class PlaylistStore {
  PlaylistStore._();

  static const _key = 'playlist_library_v1';

  static PlaylistLibrary _library = PlaylistLibrary();
  static bool _loaded = false;

  /// 变更计数，片单页监听它重建。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static PlaylistLibrary get library => _library;

  static Future<PlaylistLibrary> load() async {
    if (_loaded) return _library;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _library = PlaylistLibrary.decode(prefs.getString(_key) ?? '');
    } catch (_) {
      _library = PlaylistLibrary();
    }
    return _library;
  }

  static Future<void> save() async {
    revision.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, _library.encode());
    } catch (_) {
      // 落盘失败不挡本次会话使用。
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _loaded = false;
    _library = PlaylistLibrary();
    revision.value = 0;
  }
}
