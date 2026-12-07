import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_site_modules.dart';

/// 2026-12-08 用户令：
///
/// 「内置站点卸载要直接从内部删除，也能从外部安装、更新、替换。」
///
/// 这里钉住四条：① 卸载 = 模块文件真删、重新装载不复活；② 从外部安装
/// 单站 / 包 / 数组都能吃；③ 同 id 再装 = 替换更新，字段以新文件为准；
/// ④ 随包快照仍在，能一键装回。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('builtin-modules-test');
    BuiltinSiteModules.resetForTest();
    BuiltinSiteModules.rootOverride = root;
  });

  tearDown(() async {
    BuiltinSiteModules.rootOverride = null;
    BuiltinSiteModules.resetForTest();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Directory> sitesDir() => BuiltinSiteModules.modulesDir();

  test('首次装载把随包清单铺成一个个模块文件', () async {
    await BuiltinSiteModules.load();
    expect(BuiltinSiteModules.isLoaded, isTrue);
    expect(BuiltinSiteModules.all, isNotEmpty);
    final files = await sitesDir()
        .then((dir) => dir.list().where((e) => e.path.endsWith('.json')).toList());
    expect(files.length, BuiltinSiteModules.all.length);
    final bundledFile = File('${root.path}/site_modules/bundled.json');
    expect(await bundledFile.exists(), isTrue);
  });

  test('卸载是真删文件，重新装载不会复活', () async {
    await BuiltinSiteModules.load();
    final id = BuiltinSiteModules.all.first.id;
    final before = BuiltinSiteModules.all.length;
    final moduleFile = File(
      '${(await sitesDir()).path}/${id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.json',
    );

    await BuiltinSiteModules.uninstall(id);

    expect(BuiltinSiteModules.contains(id), isFalse);
    expect(BuiltinSiteModules.all.length, before - 1);
    expect(await moduleFile.exists(), isFalse, reason: '模块文件必须被真删');

    // 模拟重启：丢内存重载一次
    await BuiltinSiteModules.load();
    expect(BuiltinSiteModules.contains(id), isFalse);
  });

  test('装回：按随包快照把模块文件写回来', () async {
    await BuiltinSiteModules.load();
    final id = BuiltinSiteModules.all.first.id;
    await BuiltinSiteModules.uninstall(id);
    final ok = await BuiltinSiteModules.install(id);
    expect(ok, isTrue);
    expect(BuiltinSiteModules.contains(id), isTrue);
    await BuiltinSiteModules.load();
    expect(BuiltinSiteModules.contains(id), isTrue);
  });

  test('外部安装：单站对象写进模块目录，站表立即可见', () async {
    await BuiltinSiteModules.load();
    const moduleJson = '''
{
  "id": "ext_demo",
  "name": "外部测试站",
  "zone": "drama",
  "bridge": "maccms",
  "version": "1.0",
  "params": {"base": "https://demo.example/api.php/provide/vod"},
  "categories": [{"id": "all", "name": "全部"}]
}''';
    final result = await BuiltinSiteModules.installFromText(moduleJson);
    expect(result.installed, 1);
    expect(result.replaced, 0);
    final module = BuiltinSiteModules.byId('ext_demo')!;
    expect(module.name, '外部测试站');
    expect(module.bridge, 'maccms');
    expect(module.params['base'], contains('demo.example'));

    // 重启后仍在（真落盘了）
    await BuiltinSiteModules.load();
    expect(BuiltinSiteModules.byId('ext_demo'), isNotNull);
  });

  test('外部更新：同 id 覆盖 = 替换，字段以新文件为准', () async {
    await BuiltinSiteModules.load();
    await BuiltinSiteModules.installFromText(
      '{"sites":[{"id":"ext_up","name":"旧名字","zone":"drama"}]}',
    );
    expect(BuiltinSiteModules.byId('ext_up')!.name, '旧名字');

    final result = await BuiltinSiteModules.installFromText(
      '{"id":"ext_up","name":"新名字","zone":"short","version":"2.0"}',
    );
    expect(result.installed, 0);
    expect(result.replaced, 1);
    final module = BuiltinSiteModules.byId('ext_up')!;
    expect(module.name, '新名字');
    expect(module.isShortZone, isTrue);
    expect(module.version, '2.0');
  });

  test('外部安装也吃数组形态，坏文件不掀整批', () async {
    await BuiltinSiteModules.load();
    final result = await BuiltinSiteModules.installFromText(
      '[{"id":"a1","name":"A1"},{"id":"a2","name":"A2"}]',
    );
    expect(result.installed, 2);
    final bad = await BuiltinSiteModules.installFromText('{"foo":1}');
    expect(bad.failed, 1);
    expect(bad.messages, isNotEmpty);
    // 之前装的不受影响
    expect(BuiltinSiteModules.byId('a1'), isNotNull);
  });

  test('导出：单站与整包都是可再导入的 JSON', () async {
    await BuiltinSiteModules.load();
    await BuiltinSiteModules.installFromText(
      '{"id":"ext_exp","name":"导出站","zone":"drama"}',
    );
    final single = BuiltinSiteModules.moduleJson('ext_exp')!;
    expect(jsonDecode(single)['id'], 'ext_exp');

    final bundle = jsonDecode(BuiltinSiteModules.exportBundleJson()) as Map;
    expect(bundle['sites'], isA<List>());
    expect(
      (bundle['sites'] as List).any((item) => item['id'] == 'ext_exp'),
      isTrue,
    );
  });

  test('全部恢复：删掉的全部模块按快照装回，外部站不动', () async {
    await BuiltinSiteModules.load();
    await BuiltinSiteModules.installFromText(
      '{"id":"ext_keep","name":"外部保留站"}',
    );
    final total = BuiltinSiteModules.all.length;
    await BuiltinSiteModules.setAllInstalled(false);
    expect(BuiltinSiteModules.all, isEmpty);

    await BuiltinSiteModules.setAllInstalled(true);
    expect(BuiltinSiteModules.all.length, BuiltinSiteModules.bundled.length);
    expect(BuiltinSiteModules.contains('ext_keep'), isFalse);
    expect(BuiltinSiteModules.bundled.length, lessThanOrEqualTo(total));
  });

  test('全部删光后重启不会自己铺回来，恢复要手动', () async {
    await BuiltinSiteModules.load();
    await BuiltinSiteModules.setAllInstalled(false);
    expect(BuiltinSiteModules.all, isEmpty);

    await BuiltinSiteModules.load();
    expect(BuiltinSiteModules.all, isEmpty, reason: '真删就是真删，重启不能复活');

    await BuiltinSiteModules.setAllInstalled(true);
    expect(BuiltinSiteModules.all.length, BuiltinSiteModules.bundled.length);
  });

  test('外部站单独删除：只删它一个', () async {
    await BuiltinSiteModules.load();
    final before = BuiltinSiteModules.all.length;
    await BuiltinSiteModules.installFromText(
      '{"id":"ext_del","name":"待删外部站"}',
    );
    expect(BuiltinSiteModules.all.length, before + 1);
    await BuiltinSiteModules.uninstallExternal('ext_del');
    expect(BuiltinSiteModules.all.length, before);
    expect(BuiltinSiteModules.contains('ext_del'), isFalse);
  });
}
