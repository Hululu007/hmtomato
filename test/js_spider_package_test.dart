import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_interface_install.dart';
import 'package:fqapp/services/js_spider_package.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 猫影视 / CatVod「js 接口」的导入链路（2026-12-08 用户令）：
/// 一条 `…/index.js.md5` 索引地址要能认出 js 地址、校验摘要、把一个
/// 文件里打的多个站分开注册；zip 本地包同样能装。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('接口地址解析', () {
    test('index.js.md5 折算出 js 与 md5 两个地址', () {
      final target = resolveJsInterfaceTarget(
        'https://raw.githubusercontent.com/fiihxrt/cat/refs/heads/main/index.js.md5',
      );
      expect(
        target.jsUrl,
        'https://raw.githubusercontent.com/fiihxrt/cat/refs/heads/main/index.js',
      );
      expect(target.md5Url, endsWith('index.js.md5'));
      expect(target.kind, JsInterfaceTargetKind.spider);
    });

    test('直接给 .js 时同目录补 .md5', () {
      final target = resolveJsInterfaceTarget('https://a.com/x/index.js');
      expect(target.jsUrl, 'https://a.com/x/index.js');
      expect(target.md5Url, 'https://a.com/x/index.js.md5');
    });

    test('给目录或裸域名时补 index.js', () {
      expect(
        resolveJsInterfaceTarget('https://a.com/cat/').jsUrl,
        'https://a.com/cat/index.js',
      );
      expect(
        resolveJsInterfaceTarget('https://a.com/cat').md5Url,
        'https://a.com/cat/index.js.md5',
      );
    });

    test('config.json 与 zip 分别走各自通道', () {
      expect(
        resolveJsInterfaceTarget('https://a.com/config.json').kind,
        JsInterfaceTargetKind.tvboxConfig,
      );
      expect(
        resolveJsInterfaceTarget('https://a.com/pack.zip').kind,
        JsInterfaceTargetKind.archive,
      );
    });

    test('不带 http(s) 的地址直接报错，不猜', () {
      expect(
        () => resolveJsInterfaceTarget('index.js.md5'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('md5 校验', () {
    final bytes = utf8.encode('var spider={};');
    final expected = md5.convert(bytes).toString();

    test('.md5 文件里带文件名也能取出摘要', () {
      expect(parseMd5File('$expected  index.js'), expected);
      expect(parseMd5File(expected.toUpperCase()), expected);
      expect(parseMd5File('没有摘要'), isNull);
    });

    test('对得上就过，对不上给期望/实际', () {
      expect(verifyJsMd5(bytes, expected).ok, isTrue);
      final bad = verifyJsMd5(bytes, '00000000000000000000000000000000');
      expect(bad.ok, isFalse);
      expect(bad.failureText, contains('md5 校验不通过'));
    });

    test('没有 md5 文件时不校验', () {
      expect(verifyJsMd5(bytes, null).ok, isTrue);
      expect(verifyJsMd5(bytes, '').ok, isTrue);
    });
  });

  group('源码形态识别', () {
    const serverSource = '''
var NcatSpider=(function(){
  return {meta:{key:'ncat',name:'「直」网飞猫',type:3},api:async t=>{
    t.post('/init',async()=>{});
    t.post('/homeVod',async()=>{return {list:[]}});
  }};
})();
var PanSpider=(function(){
  return {meta:{key:'guipian_pan',name:'「盘」挥不去的帧',type:3},api:async app=>{
    app.post('/home',async()=>{return {class:[]}});
  }};
})();
''';

    test('路由型接口认得出，并且一站一条', () {
      final pkg = analyzeJsSpider(serverSource);
      expect(pkg.form, JsSpiderForm.catvodServer);
      expect(pkg.sites.map((s) => s.key), ['ncat', 'guipian_pan']);
      expect(pkg.sites.first.name, '「直」网飞猫');
      expect(pkg.hasBlockingDependency, isFalse);
    });

    test('经典蜘蛛认得出', () {
      const classic = '''
var spider = {
  init: function(){},
  homeContent: function(){ return {}; },
  categoryContent: function(tid, pg){ return {}; },
  detailContent: function(ids){ return {}; },
  playerContent: function(flag, id){ return {}; }
};
''';
      final pkg = analyzeJsSpider(classic);
      expect(pkg.form, JsSpiderForm.classic);
      expect(pkg.sites, isEmpty);
    });

    test('node 依赖会被点出来；路由型已有 Node 垫片不再报缺口', () {
      const withNode = '''
var S=(function(){
  const crypto=require('node:crypto');
  return {meta:{key:'x',name:'X',type:3},api:async t=>{ t.post('/home',async()=>{}); }};
})();
''';
      final pkg = analyzeJsSpider(withNode);
      expect(pkg.needsNodeCrypto, isTrue);
      expect(pkg.form, JsSpiderForm.catvodServer);
      expect(pkg.runtimeNote, isEmpty);
    });

    test('站名里的 JS 转义还原成中文', () {
      const escaped = '''
var S={meta:{key:'duoduo',name:'\\u300C\\u76D8\\u300D\\u591A\\u591A',type:3},api:async t=>{ t.post('/home',async()=>{}) }};
''';
      final sites = extractJsSpiderSites(escaped);
      expect(sites.single.name, '「盘」多多');
    });

    test('网页应用包不当接口用', () {
      final pkg = analyzeJsSpider(
        'globalThis.websiteBundle = function(){ return "<html></html>"; };',
      );
      expect(pkg.form, JsSpiderForm.websiteBundle);
    });
  });

  group('zip 本地包', () {
    Uint8List buildZip(Map<String, String> files) {
      final archive = Archive();
      for (final entry in files.entries) {
        final data = utf8.encode(entry.value);
        archive.addFile(ArchiveFile(entry.key, data.length, data));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test('优先取 index.js，顺带取出 md5 与 config', () {
      final zip = buildZip({
        'pack/other.js': 'var other=1;',
        'pack/index.js': 'var spider={homeContent:function(){}};',
        'pack/index.js.md5': '${'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}  index.js',
        'pack/index.config.js': 'var config = {color:[]};',
      });
      final archive = extractJsInterfaceFromArchive(zip);
      expect(archive.jsName, 'pack/index.js');
      expect(archive.js, contains('homeContent'));
      expect(archive.md5HexValue, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
      expect(archive.configJs, contains('color'));
    });

    test('包里没有 js 就明确报错', () {
      final zip = buildZip({'readme.txt': 'hello'});
      expect(
        () => extractJsInterfaceFromArchive(zip),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('端到端安装（假下载）', () {
    late DirectoryTemp temp;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      temp = DirectoryTemp.create();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return temp.path;
          }
          return null;
        },
      );
    });

    tearDown(() => temp.dispose());

    const multiSite = '''
var A=(function(){
  return {meta:{key:'aaa',name:'甲站',type:3},api:async t=>{ t.post('/home',async()=>{ return {class:[]} }); }};
})();
var B=(function(){
  return {meta:{key:'bbb',name:'乙站',type:3},api:async t=>{ t.post('/home',async()=>{ return {class:[]} }); }};
})();
''';

    test('一条 md5 索引装出两个站，md5 校验通过', () async {
      final jsBytes = utf8.encode(multiSite);
      final digest = md5.convert(jsBytes).toString();
      final fetched = <String>[];
      final result = await installJsInterface(
        registry: SourceRegistry.instance,
        rawUrl: 'https://example.com/cat/index.js.md5',
        contentType: ContentType.video,
        fetch: (url) async {
          fetched.add(url);
          if (url.endsWith('.md5')) return Uint8List.fromList(utf8.encode('$digest  index.js'));
          return Uint8List.fromList(jsBytes);
        },
      );
      expect(fetched.first, endsWith('index.js.md5'));
      expect(result.entries.length, 2);
      expect(result.entries.map((e) => e.name), ['甲站', '乙站']);
      expect(result.summary, contains('md5 已校验'));
      expect(result.entries.first.extra['siteKey'], 'aaa');
      expect(result.entries.first.kind, SourceKind.jsImport);
    });

    test('md5 对不上就不装（不静默放过）', () async {
      await expectLater(
        installJsInterface(
          registry: SourceRegistry.instance,
          rawUrl: 'https://example.com/cat/index.js.md5',
          fetch: (url) async {
            if (url.endsWith('.md5')) {
              return Uint8List.fromList(utf8.encode('00000000000000000000000000000000  index.js'));
            }
            return Uint8List.fromList(utf8.encode(multiSite));
          },
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('md5 校验不通过'),
          ),
        ),
      );
    });

    test('zip 包同样能装，且包内 md5 生效', () async {
      final jsBytes = utf8.encode(multiSite);
      final digest = md5.convert(jsBytes).toString();
      final archive = Archive()
        ..addFile(
          ArchiveFile('index.js', jsBytes.length, jsBytes),
        )
        ..addFile(
          ArchiveFile(
            'index.js.md5',
            digest.length,
            utf8.encode(digest),
          ),
        );
      final zip = Uint8List.fromList(ZipEncoder().encode(archive));
      final result = await installJsInterface(
        registry: SourceRegistry.instance,
        rawUrl: 'https://example.com/猫源.zip',
        fetch: (_) async => zip,
      );
      expect(result.entries.length, 2);
    });

    test('「添加接口」贴猫源 .js.md5 地址也能装（不再当成 JSON）', () async {
      final jsBytes = utf8.encode(multiSite);
      final digest = md5.convert(jsBytes).toString();
      final result = await installInterfaceAddress(
        registry: SourceRegistry.instance,
        name: '猫源测试',
        rawUrl: 'https://example.com/dist/index.js.md5',
        fetch: (url) async {
          if (url.endsWith('.md5')) {
            return Uint8List.fromList(utf8.encode(digest));
          }
          return Uint8List.fromList(jsBytes);
        },
      );
      expect(result.ok, isTrue);
      expect(result.name, '猫源测试');
      expect(result.ids.length, 2, reason: '一个文件里两个站要按站分别登记');
      expect(result.summary, contains('2 个站'));
    });

    test('「添加接口」选本地 js 文件同样按站展开', () async {
      final result = await installInterfaceLocalFile(
        registry: SourceRegistry.instance,
        content: multiSite,
        fileName: 'xptv.js',
      );
      expect(result.ok, isTrue);
      expect(result.ids.length, 2);
      expect(result.name, '甲站');
      final entries = [
        for (final id in result.ids)
          SourceRegistry.instance.custom.firstWhere((e) => e.id == id),
      ];
      expect(entries.map((e) => e.name), ['甲站', '乙站']);
    });
  });
}

/// dart:io 的临时目录在这次用例里只用到路径，包一层方便释放。
class DirectoryTemp {
  DirectoryTemp._(this.path);

  final String path;

  factory DirectoryTemp.create() {
    // ignore: avoid_slow_async_io
    final dir = _createSync();
    return DirectoryTemp._(dir);
  }

  static String _createSync() {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final dir = Directory('/tmp/js_interface_test_$stamp')
      ..createSync(recursive: true);
    return dir.path;
  }

  void dispose() {
    final dir = Directory(path);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
