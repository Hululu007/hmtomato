import 'package:shared_preferences/shared_preferences.dart';

import '../hiker/haikuo_store.dart';
import 'app_log.dart';
import 'builtin_core_mode.dart';
import 'builtin_site_modules.dart';
import 'library_store.dart';
import 'search_history_store.dart';
import 'shelf_store.dart';
import 'source_registry.dart';

/// 空壳版覆盖安装一次性清理（2026-12-09 用户令）：
/// 旧版覆盖升级到空壳版首次启动，清历史+全部已装/导入站点，
/// 只留番茄红果默认+市场核心入口；书架手动收藏/设置保留。
/// 标记位防重复；全新安装只落标记不清（本来就没数据）。
class ShellUpgradeClean {
  ShellUpgradeClean._();

  static const doneKey = 'shell_upgrade_clean_v1';

  /// 市场装卸账 prefs 键（清站点时一并清账，核心包也算已装站点）。
  static const marketLedgerKeys = <String>[
    'fxp_market_installed_v1',
    'fxp_market_sitemod_ids_v1',
    'fxp_market_hiker_ids_v1',
  ];

  /// 有旧数据迹象的 prefs 键（全新安装没有这些）。
  static const priorDataKeys = <String>[
    'juhe_custom_sources',
    'builtin_sites_film_strip_v1',
    'fxp_market_installed_v1',
    'search_history_v1',
    'hist',
  ];

  /// 纯判定：已清过跳过；无旧数据只落标记；有旧数据才真清。
  static ShellCleanAction decide({
    required bool done,
    required bool hasPriorData,
  }) {
    if (done) return ShellCleanAction.skip;
    if (!hasPriorData) return ShellCleanAction.markOnly;
    return ShellCleanAction.clean;
  }

  /// 站点行该不该清：番茄红果保留、听读保留，其余全清。
  static bool shouldRemoveSource({
    required String id,
    required String contentType,
  }) {
    if (BuiltinCoreMode.keepSiteIds.contains(id)) return false;
    if (BuiltinCoreMode.readingContentTypes.contains(contentType.trim())) {
      return false;
    }
    return true;
  }

  /// 启动调用（站表/历史装载后）。失败不挡启动，下次启动重试
  /// （标记只在成功后落，清理动作本身幂等）。
  static Future<ShellCleanAction> runOnce({
    Future<void> Function()? cleanOverride,
    bool? hasPriorDataOverride,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final done = prefs.getBool(doneKey) == true;
      final hasPrior =
          hasPriorDataOverride ??
          (priorDataKeys.any(prefs.containsKey) ||
              LibraryStore.instance.historySnapshot().isNotEmpty);
      final action = decide(done: done, hasPriorData: hasPrior);
      if (action == ShellCleanAction.skip) return action;
      if (action == ShellCleanAction.clean) {
        await (cleanOverride ?? _clean)();
      }
      await prefs.setBool(doneKey, true);
      AppLog.i('shell-clean', '空壳升级清理: $action');
      return action;
    } catch (error, stack) {
      AppLog.w('shell-clean', '空壳升级清理失败，下次启动重试',
          error: error, stack: stack);
      return ShellCleanAction.skip;
    }
  }

  static Future<void> _clean() async {
    // 历史：播放/阅读历史+已看集、搜索历史、书架自动入架条目
    // （手动收藏保留）。
    await LibraryStore.instance.clearHistory();
    await SearchHistoryStore.instance.clear();
    await ShelfStore.instance.clearAutoHistory();
    // 站点：海阔规则全清、外部模块全删、登记表非保留行全删。
    await HaikuoStore().clear();
    await BuiltinSiteModules.removeExternalModules();
    final registry = SourceRegistry.instance;
    await registry.load();
    final removeIds = [
      for (final s in registry.custom)
        if (shouldRemoveSource(
          id: s.id,
          contentType: s.contentType.name,
        ))
          s.id,
    ];
    if (removeIds.isNotEmpty) {
      await registry.removeCustomBatch(removeIds);
    }
    // 市场账+核心模式回空壳（核心包要重新从市场装）。
    final prefs = await SharedPreferences.getInstance();
    for (final key in marketLedgerKeys) {
      await prefs.remove(key);
    }
    await BuiltinCoreMode.setInstalled(false);
    try {
      await registry.setFilmSitesUnlocked(false);
      await registry.refreshAfterCoreModeChange();
    } catch (_) {}
  }
}

enum ShellCleanAction { skip, markOnly, clean }
