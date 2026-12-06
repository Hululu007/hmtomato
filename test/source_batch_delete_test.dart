import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';
import 'package:fqapp/services/site_library.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 站点列表弹窗批量选择 → 一键删除／卸载（2026-12-06 用户令）：
/// 登记表批量删（Python 副本清理、站点库行记墓碑不复活）、海阔规则
/// 库批量卸载。弹窗 UI 的勾选/全选另由 widget 测试覆盖。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final registry = SourceRegistry.instance;

  setUp(() {
    registry.debugResetForTest();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    registry.debugSqlStationsOverride = null;
    registry.debugSqlImportedOverride = null;
    registry.debugSqlBundledOverride = null;
    registry.debugSqlLoadFailedOverride = null;
  });

  Map<String, dynamic> row(
    String id,
    String kind,
    Map<String, dynamic> extra,
  ) => {
    'id': id,
    'name': id,
    'kind': kind,
    'address': '',
    'detail': '',
    'enabled': true,
    'extra': extra,
  };

  test('批量删除导入站：一次删多条、Python 副本清理、返回真删条数', () async {
    final temp = await Directory.systemTemp.createTemp('juhe_batch_remove_');
    final a = File('${temp.path}/a.py');
    final b = File('${temp.path}/b.py');
    await a.writeAsString('a');
    await b.writeAsString('b');
    try {
      SharedPreferences.setMockInitialValues({
        'juhe_custom_sources': jsonEncode([
          row('import_a', 'pyImport', {
            'path': a.path,
            'contentType': 'video',
          }),
          row('import_b', 'pyImport', {
            'path': b.path,
            'contentType': 'video',
          }),
          row('import_keep', 'pyImport', {
            'path': '${temp.path}/keep.py',
            'contentType': 'video',
          }),
        ]),
      });
      final removed = await registry.removeCustomBatch([
        'import_a',
        'import_b',
        'missing_id',
      ]);
      expect(removed, 2);
      expect(registry.customById('import_a'), isNull);
      expect(registry.customById('import_b'), isNull);
      expect(registry.customById('import_keep'), isNotNull);
      expect(await a.exists(), isFalse);
      expect(await b.exists(), isFalse);
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  });

  test('空选择不写盘、不动任何条目', () async {
    SharedPreferences.setMockInitialValues({
      'juhe_custom_sources': jsonEncode([
        row('import_a', 'pyImport', {'contentType': 'video'}),
      ]),
    });
    expect(await registry.removeCustomBatch(const []), 0);
    expect(await registry.removeCustomBatch(const ['', ' ']), 0);
    await registry.load();
    expect(registry.customById('import_a'), isNotNull);
  });

  test('站点库行批量删除后对账不复活，未删行的照旧在', () async {
    const stations = <SiteLibraryStation>[
      SiteLibraryStation(
        siteId: 'seed_a',
        canonId: 'a',
        name: 'A 站',
        kind: 'pyImport',
        zone: 'video',
        contentType: 'video',
        isAdult: false,
        sortOrder: 1,
        fileName: 'a.py',
        codeFilePath: '/tmp/sql/a.py',
      ),
      SiteLibraryStation(
        siteId: 'seed_b',
        canonId: 'b',
        name: 'B 站',
        kind: 'pyImport',
        zone: 'video',
        contentType: 'video',
        isAdult: false,
        sortOrder: 2,
        fileName: 'b.py',
        codeFilePath: '/tmp/sql/b.py',
      ),
    ];
    registry.debugSqlStationsOverride = stations;
    registry.debugSqlImportedOverride = true;
    await registry.syncSqlSites();
    expect(registry.customById('seed_a'), isNotNull);
    expect(registry.customById('seed_b'), isNotNull);

    expect(await registry.removeCustomBatch(['seed_a']), 1);
    expect(registry.customById('seed_a'), isNull);

    // 再对账：删掉的那条不许被站点库重建出来。
    await registry.syncSqlSites();
    expect(registry.customById('seed_a'), isNull);
    expect(registry.customById('seed_b'), isNotNull);
  });

  test('海阔站批量卸载：一次删多条规则，重启读库也为空', () async {
    final temp = await Directory.systemTemp.createTemp('haikuo_batch_');
    try {
      final store = HaikuoStore(rootOverride: temp);
      await store.addAll([
        HaikuoProgram(id: 'p1', name: '规则一', script: 'var a = 1;'),
        HaikuoProgram(id: 'p2', name: '规则二', script: 'var b = 2;'),
        HaikuoProgram(id: 'p3', name: '规则三', script: 'var c = 3;'),
      ]);
      final programs = await store.list();
      expect(programs, hasLength(3));
      final ids = [
        for (final program in programs)
          if (program.id != 'p2') hikerSiteIdOf(program),
      ];
      expect(await uninstallHikerSites(ids, store: store), 2);

      final fresh = HaikuoStore(rootOverride: temp);
      final left = await fresh.list();
      expect([for (final program in left) program.id], ['p2']);
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  });
}
