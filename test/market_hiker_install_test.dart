import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';
import 'package:fqapp/services/fxp/fxp_package.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 市场海阔分发接线（接手 12.46 P-12，新件）：installable 放行 hiker、
/// 现造 hiker 包点装进扩展区、卸载账净＋sidecar 清空、名匹配兜底、
/// 非 hiker 包回归。真机实播待用户侧验证，测试内以 importBytes 落账
/// ＋规则详情链可取（分类与搜索地址齐全）为准。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;

  const hikerPluginId = 'com.fanren.plugin.hiker.huangguo';
  const hikerName = '🔞黄果短剧';
  const hikerVersion = '4.0.0';

  MarketPluginEntry entryOf({
    required String pluginId,
    required List<int> bytes,
    String name = hikerName,
    String version = hikerVersion,
    String category = 'hiker',
  }) {
    return MarketPluginEntry.fromJson({
      'pluginId': pluginId,
      'name': name,
      'version': version,
      'url': 'packages/${pluginId.split('.').last}.exe',
      'format': 'fxp1',
      'sha256': sha256.convert(bytes).toString(),
      'size': bytes.length,
      'stations': 0,
      'category': category,
      'updatedAt': '2026-12-07',
    })!;
  }

  /// 用一条真规则 JSON 现造 hiker FXPK 包（stations 为空，包内至多一段
  /// hiker 载荷）。
  List<int> hikerPackageBytes(List<int> ruleBytes) {
    return buildFxpPackageBytes(
      pluginId: hikerPluginId,
      name: hikerName,
      version: hikerVersion,
      payloads: [(type: 'hiker', name: 'rule.json', bytes: ruleBytes)],
    );
  }

  Future<Map<String, List<String>>> readSidecar() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('fxp_market_hiker_v1');
    if (raw == null || raw.isEmpty) {
      return <String, List<String>>{};
    }
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map(
      (k, v) => MapEntry(k, [for (final id in (v as List)) '$id']),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    support = await Directory.systemTemp.createTemp('hiker_market_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return support.path;
          }
          if (call.method == 'getApplicationDocumentsDirectory') {
            return support.path;
          }
          if (call.method == 'getTemporaryDirectory') return support.path;
          return null;
        });
    SourceRegistry.instance.debugResetForTest();
  });

  tearDown(() async {
    PluginMarketStore.downloadBytesForTest = null;
    SourceRegistry.instance.debugResetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    if (await support.exists()) await support.delete(recursive: true);
  });

  List<int> ruleBytes() =>
      File('test/fixtures/hiker/1796544611_黄果短剧.json').readAsBytesSync();

  group('installable 放行 hiker', () {
    test('hiker 条目可装、原因空', () {
      final entry = entryOf(pluginId: hikerPluginId, bytes: const [1, 2, 3]);
      expect(entry.fxpKind, 'hiker');
      expect(entry.installable, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('hiker 不设类目限制：非 hiker 类目同样放行', () {
      final entry = entryOf(
        pluginId: hikerPluginId,
        bytes: const [1, 2, 3],
        category: '短剧',
      );
      expect(entry.installable, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('仓库索引里的黄果 hiker 条目真绿', () {
      final text = File('test/fixtures/market_index.json').readAsStringSync();
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      final rows = decoded['plugins'] as List;
      final entry = rows
          .map(
            (row) => MarketPluginEntry.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .firstWhere((e) => e?.pluginId == hikerPluginId);
      expect(entry, isNotNull);
      expect(entry!.installable, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('未知形态仍判不可装、文案不动', () {
      final entry = entryOf(
        pluginId: 'com.fanren.plugin.mystery.demo',
        bytes: const [1, 2, 3],
        category: '影视',
      );
      expect(entry.installable, isFalse);
      expect(entry.unsupportedReason, '这类插件本版没有对应的运行入口');
    });
  });

  group('hiker 包点装', () {
    test('现造 hiker 包点装：扩展区出现、账与 sidecar 落地', () async {
      final bytes = hikerPackageBytes(ruleBytes());
      final entry = entryOf(pluginId: hikerPluginId, bytes: bytes);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;

      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(outcome.message, '已装好 1 条海阔规则');
      expect(outcome.addedSites, 1);

      // 已装账：pluginId → 版本。
      final installed = await PluginMarketStore.instance.installedVersions();
      expect(installed[hikerPluginId], hikerVersion);

      // 仓库落账：恰一条规则，名与规则本名一致。
      final programs = await HaikuoStore().list();
      expect(programs.length, 1);
      final program = programs.single;
      expect(program.name, hikerName);

      // sidecar：pluginId → 该规则 program id。
      final sidecar = await readSidecar();
      expect(sidecar[hikerPluginId], [program.id]);

      // 扩展区出现：hiker: 前缀条目，与本地导入同列。
      final zoneEntries = await hikerPluginZoneEntries();
      expect(
        zoneEntries
            .where((e) => e.id == 'hiker:${program.id}' && e.name == hikerName)
            .length,
        1,
      );

      // 详情链可取：规则解析出分类与搜索地址（真机实播待用户侧验证）。
      final rule = HaikuoRuleData.tryParse(program);
      expect(rule, isNotNull);
      expect(rule!.classes, isNotEmpty);
      expect(rule.searchUrl, isNotEmpty);
    });

    test('重复点装同名规则：原位替换不堆条目', () async {
      final bytes = hikerPackageBytes(ruleBytes());
      final entry = entryOf(pluginId: hikerPluginId, bytes: bytes);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final store = PluginMarketStore.instance;

      final first = await store.install(entry);
      expect(first.ok, isTrue, reason: first.message);
      final second = await store.install(entry);
      expect(second.ok, isTrue, reason: second.message);

      final programs = await HaikuoStore().list();
      expect(programs.length, 1);
      final sidecar = await readSidecar();
      expect(sidecar[hikerPluginId], [programs.single.id]);
    });

    test('hiker 载荷不是规则 JSON：整单失败、不落账', () async {
      final bytes = hikerPackageBytes(utf8.encode('not a rule'));
      final entry = entryOf(pluginId: hikerPluginId, bytes: bytes);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;

      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isFalse);
      expect(await HaikuoStore().list(), isEmpty);
      final installed = await PluginMarketStore.instance.installedVersions();
      expect(installed.containsKey(hikerPluginId), isFalse);
      expect(await readSidecar(), isEmpty);
    });
  });

  group('hiker 包卸载', () {
    Future<MarketPluginEntry> installHiker() async {
      final bytes = hikerPackageBytes(ruleBytes());
      final entry = entryOf(pluginId: hikerPluginId, bytes: bytes);
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final outcome = await PluginMarketStore.instance.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      return entry;
    }

    test('卸载：账净＋sidecar 清空', () async {
      final entry = await installHiker();
      final store = PluginMarketStore.instance;

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      expect(un.message, '已卸载 1 条海阔规则');

      expect(await HaikuoStore().list(), isEmpty);
      expect(await hikerPluginZoneEntries(), isEmpty);
      final installed = await store.installedVersions();
      expect(installed.containsKey(hikerPluginId), isFalse);
      final sidecar = await readSidecar();
      expect(sidecar.containsKey(hikerPluginId), isFalse);
    });

    test('卸载兜底：sidecar 缺失时按名唯一匹配摘除', () async {
      final entry = await installHiker();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('fxp_market_hiker_v1');

      final un = await PluginMarketStore.instance.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      expect(un.message, '已卸载 1 条海阔规则');
      expect(await HaikuoStore().list(), isEmpty);
    });

    test('卸载兜底：名匹配不到时不猜、只摘已装账', () async {
      await installHiker();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('fxp_market_hiker_v1');

      final renamed = entryOf(
        pluginId: hikerPluginId,
        bytes: const [1, 2, 3],
        name: '不存在的名字',
      );
      final un = await PluginMarketStore.instance.uninstall(renamed);
      expect(un.ok, isTrue, reason: un.message);
      expect(un.message, '已从已装列表移除');
      // 规则还在：不猜、不错删。
      final programs = await HaikuoStore().list();
      expect(programs.length, 1);
      expect(programs.single.name, hikerName);
      // 已装账已摘。
      final installed = await PluginMarketStore.instance.installedVersions();
      expect(installed.containsKey(hikerPluginId), isFalse);
    });
  });

  group('非 hiker 包回归', () {
    test('py 真包照旧：点装登记、卸载文案不变', () async {
      final bytes = await File(
        'test/fixtures/samples/com_fanren_plugin_py_ai2026.fxp',
      ).readAsBytes();
      final parsed = parseFxpPackage(bytes);
      final entry = entryOf(
        pluginId: parsed.manifest.pluginId,
        bytes: bytes,
        name: parsed.manifest.name,
        version: parsed.manifest.version,
        category: '影视',
      );
      PluginMarketStore.downloadBytesForTest = (_) async => bytes;
      final store = PluginMarketStore.instance;

      final outcome = await store.install(entry);
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(outcome.message, '已装好 1 个站点');
      expect(outcome.addedSites, 1);
      final registry = SourceRegistry.instance;
      await registry.load();
      expect(
        registry.custom.where((e) => e.kind == SourceKind.pyImport),
        isNotEmpty,
      );

      final un = await store.uninstall(entry);
      expect(un.ok, isTrue, reason: un.message);
      expect(un.message, '已卸载 1 个站点');
      await registry.load();
      expect(
        registry.custom.where((e) => e.kind == SourceKind.pyImport),
        isEmpty,
      );
    });
  });
}
