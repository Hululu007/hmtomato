import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_core_mode.dart';
import 'package:fqapp/services/builtin_site_modules.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-08 用户报障：「内置站点卸载的站点下次启动软件又回来了」。
///
/// 定根：模块文件真删没问题，复活来自同站平行登记行（seed_/jar:/sql
/// 行）没记墓碑——启动对账按站点库全表重建、可见表拿平行行顶替裸行。
/// 这里钉住：① 卸载记墓碑、重启不回弹；② 升级新增站自动播种、墓碑
/// 站不播种且残留文件被清；③ 快照随资产刷新；④ 存储降级不全量复活；
/// ⑤ 平行行随卸载摘除记墓碑、对账不复活、装回后恢复；⑥ 可见表不列
/// 已卸载站、站源管理出已卸载行可装回。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('builtin-uninstall-test');
    SharedPreferences.setMockInitialValues({});
    BuiltinSiteModules.resetForTest();
    BuiltinSiteModules.rootOverride = root;
    SourceRegistry.instance.debugResetForTest();
    // 本文件测内置全开下的卸载墓碑：先装核心模式。
    BuiltinCoreMode.debugSetInstalled(true);
  });

  tearDown(() async {
    BuiltinSiteModules.rootOverride = null;
    BuiltinSiteModules.resetForTest();
    SourceRegistry.instance.debugResetForTest();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<File> moduleFile(String id) async {
    final dir = await BuiltinSiteModules.modulesDir();
    return File(
      '${dir.path}/${id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.json',
    );
  }

  group('模块层墓碑', () {
    test('卸载记墓碑落盘，模拟重启不回弹，未卸载站照常', () async {
      await BuiltinSiteModules.load();
      final id = BuiltinSiteModules.all.first.id;
      final other = BuiltinSiteModules.all[1].id;

      await BuiltinSiteModules.uninstall(id);
      expect(BuiltinSiteModules.contains(id), isFalse);
      expect(BuiltinSiteModules.isUninstalled(id), isTrue);

      final prefs = await SharedPreferences.getInstance();
      final tombstones =
          jsonDecode(prefs.getString(BuiltinSiteModules.uninstalledKey)!)
              as List;
      expect(tombstones, contains(id), reason: '墓碑必须持久化');

      // 模拟重启：丢内存、只靠盘上文件 + prefs 重载。
      BuiltinSiteModules.resetForTest();
      await BuiltinSiteModules.load();
      expect(BuiltinSiteModules.contains(id), isFalse, reason: '重启不许复活');
      expect(BuiltinSiteModules.isUninstalled(id), isTrue);
      expect(BuiltinSiteModules.contains(other), isTrue);
    });

    test('装回清墓碑，重启仍在', () async {
      await BuiltinSiteModules.load();
      final id = BuiltinSiteModules.all.first.id;
      await BuiltinSiteModules.uninstall(id);
      expect(await BuiltinSiteModules.install(id), isTrue);

      final prefs = await SharedPreferences.getInstance();
      final tombstones =
          jsonDecode(prefs.getString(BuiltinSiteModules.uninstalledKey)!)
              as List;
      expect(tombstones, isNot(contains(id)));

      BuiltinSiteModules.resetForTest();
      await BuiltinSiteModules.load();
      expect(BuiltinSiteModules.contains(id), isTrue);
    });

    test('升级新增站自动播种，墓碑站不播种且残留文件被清', () async {
      await BuiltinSiteModules.load();
      final goneId = BuiltinSiteModules.all.first.id;
      final newId = BuiltinSiteModules.all[1].id;
      await BuiltinSiteModules.uninstall(goneId);

      // 模拟升级：newId 是新版才出现的随包站（known 集里没有、盘上
      // 没文件）；goneId 也不在 known 集里，但记了墓碑，盘上还被
      // 人为塞回一份残留文件。
      await (await moduleFile(newId)).delete();
      final prefs = await SharedPreferences.getInstance();
      final known =
          (jsonDecode(prefs.getString(BuiltinSiteModules.knownBundledKey)!)
                  as List)
              .where((e) => e != goneId && e != newId)
              .toList();
      await prefs.setString(
        BuiltinSiteModules.knownBundledKey,
        jsonEncode(known),
      );
      await (await moduleFile(goneId)).writeAsString(
        jsonEncode(BuiltinSiteModules.bundledById(goneId)!.toJson()),
      );

      BuiltinSiteModules.resetForTest();
      await BuiltinSiteModules.load();

      expect(BuiltinSiteModules.contains(newId), isTrue, reason: '新站要播种');
      expect(BuiltinSiteModules.contains(goneId), isFalse, reason: '墓碑站不播种');
      expect(
        await (await moduleFile(goneId)).exists(),
        isFalse,
        reason: '墓碑残留文件要清掉',
      );
    });

    test('盘上快照与资产不一致时刷新', () async {
      await BuiltinSiteModules.load();
      final bundledFile = File('${root.path}/site_modules/bundled.json');
      final original = await bundledFile.readAsString();
      await bundledFile.writeAsString(
        '{"sites":[{"id":"stale_only","name":"旧快照站","zone":"drama"}]}',
      );

      BuiltinSiteModules.resetForTest();
      await BuiltinSiteModules.load();

      expect(await bundledFile.readAsString(), original);
      expect(BuiltinSiteModules.bundledById('stale_only'), isNull);
      expect(BuiltinSiteModules.bundled, isNotEmpty);
    });

    test('存储不可用降级内存模式时墓碑照样应用', () async {
      await BuiltinSiteModules.load();
      final id = BuiltinSiteModules.all.first.id;
      await BuiltinSiteModules.uninstall(id);

      // 存储根指向一个普通文件，建目录必失败 → 走内存降级。
      final blocker = File('${root.path}/blocker');
      await blocker.writeAsString('x');
      BuiltinSiteModules.resetForTest();
      BuiltinSiteModules.rootOverride = Directory(blocker.path);
      await BuiltinSiteModules.load();

      expect(BuiltinSiteModules.isLoaded, isTrue);
      expect(BuiltinSiteModules.contains(id), isFalse, reason: '降级不许全量复活');
      expect(BuiltinSiteModules.all, isNotEmpty);
    });
  });

  group('登记表平行行', () {
    const modulesJson = '''
{"sites":[
  {"id":"alpha","name":"甲站","zone":"drama","categories":[{"id":"all","name":"全部"}]},
  {"id":"beta","name":"乙站","zone":"drama","categories":[{"id":"all","name":"全部"}]}
]}''';

    SiteLibraryStation station(
      String siteId,
      String canonId,
      String name,
      String kind,
    ) => SiteLibraryStation(
      siteId: siteId,
      canonId: canonId,
      name: name,
      kind: kind,
      zone: 'drama',
      contentType: 'drama',
      isAdult: false,
      sortOrder: 0,
      jarAssetId: kind == 'jarImport' ? 'zakatv' : null,
      className: kind == 'jarImport' ? 'ZakaBeta' : null,
    );

    void seedRegistry() {
      BuiltinSiteModules.loadFromJson(modulesJson);
      final registry = SourceRegistry.instance;
      registry.debugSqlStationsOverride = [
        station('seed_alpha', 'alpha', '甲站', 'pyImport'),
        station('jar:zakatv:ZakaBeta', 'beta', '乙站', 'jarImport'),
      ];
      registry.debugSqlImportedOverride = true;
      registry.debugSqlBundledOverride = true;
    }

    test('卸载摘平行行记墓碑，对账重启不复活，装回恢复', () async {
      seedRegistry();
      final registry = SourceRegistry.instance;
      await registry.load();
      expect(registry.customById('seed_alpha'), isNotNull);
      expect(registry.customById('jar:zakatv:ZakaBeta'), isNotNull);

      await registry.uninstallBuiltinSite('alpha');
      expect(registry.customById('seed_alpha'), isNull, reason: '平行行要摘掉');
      expect(
        registry.visibleDramaSites().map((s) => s.id),
        isNot(contains('alpha')),
      );
      expect(
        registry.visibleDramaSites().map((s) => s.id),
        isNot(contains('seed_alpha')),
        reason: '平行行不许顶替裸行露脸',
      );
      final prefs = await SharedPreferences.getInstance();
      final deletedSql =
          jsonDecode(prefs.getString('juhe_deleted_sql_sites')!) as List;
      expect(deletedSql, contains('seed_alpha'), reason: 'sql 行墓碑要落盘');
      // 站源管理出已卸载行，可装回。
      final alphaEntry = registry.builtinEntries().firstWhere(
        (e) => e.id == 'alpha',
      );
      expect(alphaEntry.enabled, isFalse);

      // 模拟重启：登记表丢内存重载，启动对账不许把 alpha 建回来。
      registry.debugResetForTest();
      seedRegistry();
      // 模块层仍是已卸载态（内存模式下 loadFromJson 会全量进表，
      // 这里按真机重启口径把 alpha 卸掉再对账）。
      await BuiltinSiteModules.uninstall('alpha');
      await registry.load();
      expect(registry.customById('seed_alpha'), isNull, reason: '对账不许复活');
      expect(
        registry.customById('jar:zakatv:ZakaBeta'),
        isNotNull,
        reason: '未卸载站照常',
      );

      // 装回：清墓碑 + 对账重建平行行。
      await registry.installBuiltinSite('alpha');
      expect(registry.customById('seed_alpha'), isNotNull);
      expect(
        registry.builtinEntries().firstWhere((e) => e.id == 'alpha').enabled,
        isTrue,
      );
    });

    test('setBuiltinEnabled(false) 同样摘平行行', () async {
      seedRegistry();
      final registry = SourceRegistry.instance;
      await registry.load();
      expect(registry.customById('jar:zakatv:ZakaBeta'), isNotNull);

      await registry.setBuiltinEnabled('beta', false);
      expect(registry.customById('jar:zakatv:ZakaBeta'), isNull);
      expect(
        registry.visibleDramaSites().map((s) => s.id),
        isNot(contains('beta')),
      );

      await registry.setBuiltinEnabled('beta', true);
      expect(registry.customById('jar:zakatv:ZakaBeta'), isNotNull);
    });
  });
}
