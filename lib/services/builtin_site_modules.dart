import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// 内置站点模块层（2026-12-07 用户令）：
///
/// 「影视/短剧的内置站点从核心摘出来，通过桥嫁接播放，仍打包在 APK 里，
///  但能卸载、能安装，方便维护站点。」
///
/// 分三层：
/// - **清单层（本文件）**：`assets/builtin_sites/modules.json` 是内置站点
///   的唯一真源——站 id / 显示名 / 分类 / 所在区（短剧或影视）/ 走哪条
///   「桥」全在那里维护。改站点不用动 Dart 代码。
/// - **桥层**（`drama_site_content.dart` 的 `builtinSiteBridgeClient`）：
///   按模块声明的 `bridge` 造内容客户端——`core`（核心按 id 分派）、
///   `maccms`（苹果 CMS 接口站，参数只给基址）、`coreOnly`、
///   `coreFallback`。新增一个苹果 CMS 站只要在 JSON 里加一条。
/// - **装卸层（本文件）**：卸载 = 记进本地卸载表 + 从站表消失 + 不可播；
///   安装 = 清掉记录、从随包清单里重新注册。清单本身仍在 APK 内，所以
///   「删除」不会把安装包拆了，随时能装回来。
///
/// 失败姿态：清单读不到或解析不了时返回空表，`drama_sites.dart` 用极小
/// 兜底表顶上（不让短剧区整块空掉），并在日志里留一句。

/// 一条内置站点模块。
class BuiltinSiteModule {
  const BuiltinSiteModule({
    required this.id,
    required this.name,
    required this.zone,
    required this.categories,
    this.bridge = 'core',
    this.params = const {},
    this.version = '',
    this.description = '',
  });

  final String id;
  final String name;

  /// `short` = 短剧区；`drama` = 影视区（含午夜）。
  final String zone;

  final List<BuiltinSiteCategory> categories;

  /// 内容客户端桥名，见 [BuiltinSiteModules.bridgeNames]。
  final String bridge;

  /// 桥参数（`maccms` 用 `base`；`coreOnly`/`coreFallback` 用 `siteId`、
  /// `fallback`）。
  final Map<String, String> params;

  final String version;
  final String description;

  bool get isShortZone => zone == 'short';
}

class BuiltinSiteCategory {
  const BuiltinSiteCategory(this.id, this.name, {this.path = ''});

  final String id;
  final String name;
  final String path;
}

/// 内置站点模块注册处。
class BuiltinSiteModules {
  BuiltinSiteModules._();

  static const assetPath = 'assets/builtin_sites/modules.json';

  /// 卸载记录（模块 id 列表）的偏好键。
  static const uninstalledKey = 'builtin_site_modules_uninstalled';

  /// 清单变更计数：装卸 / 重载后自增，页面可监听它重建站表。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final Map<String, BuiltinSiteModule> _byId = {};

  /// 清单里的桥名 → 一句说明（给维护者看，也用于校验拼写）。
  static const Map<String, String> bridgeNames = {
    'core': '核心按站点 id 分派（默认）',
    'maccms': '苹果CMS 接口站（params.base 必填）',
    'coreOnly': '只走核心路由（params.siteId 可覆盖）',
    'coreFallback': '核心优先、失败回落 Dart 实现（params.fallback 必填）',
  };

  static bool _loaded = false;
  static String _formatVersion = '';
  static String _updated = '';

  static Set<String> _uninstalled = <String>{};
  static bool _uninstalledLoaded = false;

  /// 清单是否已成功装载。false 时调用方用兜底表。
  static bool get isLoaded => _loaded;

  static String get formatVersion => _formatVersion;
  static String get updated => _updated;

  /// 全部模块（清单顺序，稳定）。
  static List<BuiltinSiteModule> get all => List.unmodifiable(_byId.values);

  static BuiltinSiteModule? byId(String id) => _byId[id];

  static bool contains(String id) => _byId.containsKey(id);

  static bool _loading = false;

  /// 后台补装一次（幂等）：给「还没跑过 main 就有人读站点表」的入口兜底。
  static void ensureLoaded() {
    if (_loaded || _loading) return;
    _loading = true;
    load().whenComplete(() => _loading = false);
  }

  /// 装载随包清单。可重复调用（重载会替换整表）。
  static Future<void> load() async {
    try {
      final text = await rootBundle.loadString(assetPath);
      loadFromJson(text);
    } catch (error) {
      AppLog.w('builtin-sites', '内置站点模块清单装载失败，走兜底表', error: error);
      _loaded = false;
    }
    await _loadUninstalled();
    revision.value++;
  }

  /// 直接从 JSON 文本装载（测试与热更新共用）。
  static void loadFromJson(String text) {
    final parsed = jsonDecode(text);
    if (parsed is! Map) {
      throw const FormatException('内置站点模块清单不是对象');
    }
    _formatVersion = '${parsed['formatVersion'] ?? ''}';
    _updated = '${parsed['updated'] ?? ''}';
    final sites = parsed['sites'];
    if (sites is! List) {
      throw const FormatException('内置站点模块清单缺 sites');
    }
    final next = <String, BuiltinSiteModule>{};
    for (final raw in sites) {
      if (raw is! Map) continue;
      final id = '${raw['id'] ?? ''}'.trim();
      if (id.isEmpty) continue;
      final name = '${raw['name'] ?? ''}'.trim();
      final zone = '${raw['zone'] ?? 'drama'}'.trim() == 'short'
          ? 'short'
          : 'drama';
      final categories = <BuiltinSiteCategory>[];
      final rawCats = raw['categories'];
      if (rawCats is List) {
        for (final cat in rawCats) {
          if (cat is! Map) continue;
          final cid = '${cat['id'] ?? ''}'.trim();
          final cname = '${cat['name'] ?? ''}'.trim();
          if (cid.isEmpty && cname.isEmpty) continue;
          categories.add(
            BuiltinSiteCategory(
              cid.isEmpty ? cname : cid,
              cname.isEmpty ? cid : cname,
              path: '${cat['path'] ?? ''}',
            ),
          );
        }
      }
      if (categories.isEmpty) {
        categories.add(const BuiltinSiteCategory('all', '全部'));
      }
      var bridge = '${raw['bridge'] ?? 'core'}'.trim();
      if (bridge.isEmpty || !bridgeNames.containsKey(bridge)) bridge = 'core';
      final params = <String, String>{};
      final rawParams = raw['params'];
      if (rawParams is Map) {
        for (final entry in rawParams.entries) {
          params['${entry.key}'] = '${entry.value}';
        }
      }
      next[id] = BuiltinSiteModule(
        id: id,
        name: name.isEmpty ? id : name,
        zone: zone,
        categories: List.unmodifiable(categories),
        bridge: bridge,
        params: Map.unmodifiable(params),
        version: '${raw['version'] ?? ''}',
        description: '${raw['description'] ?? ''}',
      );
    }
    _byId
      ..clear()
      ..addAll(next);
    _loaded = true;
  }

  // ---------------------------------------------------------------------
  // 装卸
  // ---------------------------------------------------------------------

  static bool isUninstalled(String id) => _uninstalled.contains(id);

  /// 已卸载的模块 id（只含清单里还认得的，防脏数据无限长）。
  static Set<String> get uninstalledIds =>
      {for (final id in _uninstalled) if (_byId.containsKey(id)) id};

  /// 卸载：从站表消失、不可播；安装包不动，随时可装回。
  static Future<void> uninstall(String id) async {
    if (!_byId.containsKey(id)) return;
    await _loadUninstalled();
    if (_uninstalled.add(id)) {
      await _persistUninstalled();
      revision.value++;
    }
  }

  /// 安装：清掉卸载记录，模块按清单原样回来。
  static Future<void> install(String id) async {
    await _loadUninstalled();
    if (_uninstalled.remove(id)) {
      await _persistUninstalled();
      revision.value++;
    }
  }

  /// 批量安装 / 卸载（站源管理「全部恢复」用）。
  static Future<void> setAllInstalled(bool installed) async {
    await _loadUninstalled();
    if (installed) {
      if (_uninstalled.isEmpty) return;
      _uninstalled.clear();
    } else {
      _uninstalled = _byId.keys.toSet();
    }
    await _persistUninstalled();
    revision.value++;
  }

  static Future<void> _loadUninstalled() async {
    if (_uninstalledLoaded) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(uninstalledKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _uninstalled = {
            for (final item in decoded)
              if (item is String && item.isNotEmpty) item,
          };
        }
      }
    } catch (error) {
      AppLog.w('builtin-sites', '内置站点卸载表读取失败，按全部已安装处理', error: error);
    }
    _uninstalledLoaded = true;
  }

  static Future<void> _persistUninstalled() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        uninstalledKey,
        jsonEncode(_uninstalled.toList()..sort()),
      );
    } catch (error) {
      AppLog.w('builtin-sites', '内置站点卸载表写入失败', error: error);
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _byId.clear();
    _loaded = false;
    _formatVersion = '';
    _updated = '';
    _uninstalled = <String>{};
    _uninstalledLoaded = true;
    revision.value++;
  }

  @visibleForTesting
  static void seedUninstalledForTest(Iterable<String> ids) {
    _uninstalled = ids.toSet();
    _uninstalledLoaded = true;
  }
}
