import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_site_modules.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/shell_proxy_url.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 2026-12-07 用户令：「影视内置站点从核心摘出来，通过桥嫁接播放，仍打包
/// 进 APK 但能卸载、能安装，方便维护站点。」
///
/// 这里钉住这条链的四件事：
/// 1. 随包模块清单能解析出全部内置站（清单是唯一真源，代码里只留极小兜底）；
/// 2. 卸载后站表里没有它、`isBuiltinEnabled` 为假；安装后原样回来；
/// 3. 桥名拼错时退回 `core`（不给不存在的桥）；
/// 4. 海阔图片后缀（`@Referer=` / `@headers=` / `@js=` / `#originalSize#`）
///    能从地址里拆出来，变成图片请求头（指南 3.7，977 条规则用这套）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final moduleJson = File(
    'assets/builtin_sites/modules.json',
  ).readAsStringSync();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BuiltinSiteModules.resetForTest();
  });

  group('内置站点模块清单', () {
    test('随包清单能解析出全部内置站', () {
      BuiltinSiteModules.loadFromJson(moduleJson);
      expect(BuiltinSiteModules.isLoaded, isTrue);
      expect(BuiltinSiteModules.all.length, 233);
      for (final id in const [
        'original',
        'hongguo',
        'hgtv',
        'yaguo',
        'missav',
        'javrate',
      ]) {
        expect(BuiltinSiteModules.contains(id), isTrue, reason: id);
      }
      final original = BuiltinSiteModules.byId('original')!;
      expect(original.name, '番茄短剧');
      expect(original.isShortZone, isTrue);
      expect(original.bridge, 'core');
      expect(original.categories.map((c) => c.id), contains('recommend'));
    });

    test('区标记与分类随清单走：短剧 28 站、其余归影视', () {
      BuiltinSiteModules.loadFromJson(moduleJson);
      final shortCount = BuiltinSiteModules.all
          .where((m) => m.isShortZone)
          .length;
      expect(shortCount, 28);
      expect(BuiltinSiteModules.byId('missav')!.isShortZone, isFalse);
    });

    test('桥名拼错退回 core，不造野桥', () {
      BuiltinSiteModules.loadFromJson(
        '{"sites":[{"id":"x","name":"X","bridge":"not-a-bridge"}]}',
      );
      expect(BuiltinSiteModules.byId('x')!.bridge, 'core');
    });

    test('没写分类时兜底一个「全部」', () {
      BuiltinSiteModules.loadFromJson('{"sites":[{"id":"x","name":"X"}]}');
      final module = BuiltinSiteModules.byId('x')!;
      expect(module.categories.single.id, 'all');
      expect(module.categories.single.name, '全部');
    });
  });

  group('卸载 / 安装', () {
    test('卸载后站表里消失、可用性为假；装回来原样恢复', () async {
      BuiltinSiteModules.loadFromJson(moduleJson);
      expect(dramaSites.any((s) => s.id == 'original'), isTrue);

      await BuiltinSiteModules.uninstall('original');
      expect(BuiltinSiteModules.isUninstalled('original'), isTrue);
      expect(dramaSites.any((s) => s.id == 'original'), isFalse);

      await BuiltinSiteModules.install('original');
      expect(BuiltinSiteModules.isUninstalled('original'), isFalse);
      expect(dramaSites.any((s) => s.id == 'original'), isTrue);
    });

    test('清零后站点数量回到清单全长', () async {
      BuiltinSiteModules.loadFromJson(moduleJson);
      final before = dramaSites.length;
      await BuiltinSiteModules.uninstall('hongguo');
      await BuiltinSiteModules.uninstall('missav');
      expect(dramaSites.length, before - 2);
      await BuiltinSiteModules.install('hongguo');
      await BuiltinSiteModules.install('missav');
      expect(dramaSites.length, before);
    });
  });

  group('海阔图片后缀头（指南 3.7）', () {
    test('@Referer= 与 @headers= 解析成请求头，地址只留本体', () {
      final split = splitHikerPicSuffix(
        'https://img.example.com/a.jpg'
        '@Referer=https://site.example.com/'
        '@headers={"User-Agent":"UA-1","Cookie":"k=v"}',
      );
      expect(split.url, 'https://img.example.com/a.jpg');
      expect(split.headers['Referer'], 'https://site.example.com/');
      expect(split.headers['User-Agent'], 'UA-1');
      expect(split.headers['Cookie'], 'k=v');
    });

    test('@js= 吃到结尾（脚本里可能带 @），不污染头', () {
      final split = splitHikerPicSuffix(
        'https://img.example.com/a.jpg@js=(function(){return "a@b";})()',
      );
      expect(split.url, 'https://img.example.com/a.jpg');
      expect(split.headers, isEmpty);
    });

    test('#originalSize# 剥掉；#ignoreImg=true# 整条作废', () {
      expect(
        splitHikerPicSuffix('https://img.example.com/a.jpg#originalSize#').url,
        'https://img.example.com/a.jpg',
      );
      expect(
        splitHikerPicSuffix('https://img.example.com/a.jpg#ignoreImg=true#').url,
        isEmpty,
      );
    });

    test('resolveCoverUrl 把后缀拆掉再返回（图片组件不会拿脏地址去请求）', () {
      final resolved = resolveCoverUrl(
        'https://img.example.com/a.jpg@Referer=https://site.example.com/',
      );
      expect(resolved.url, 'https://img.example.com/a.jpg');
      expect(resolved.headers?['Referer'], 'https://site.example.com/');
    });

    test('extraHeaders 与 URL 后缀合并，后缀优先', () {
      final resolved = resolveCoverUrl(
        'https://img.example.com/a.jpg@Referer=https://from-url.example.com/',
        extraHeaders: const {
          'Referer': 'https://from-field.example.com/',
          'User-Agent': 'UA-field',
        },
      );
      expect(resolved.headers?['Referer'], 'https://from-url.example.com/');
      expect(resolved.headers?['User-Agent'], 'UA-field');
    });

    test('普通地址行为不变：原样返回、不带额外头（headers 仍为 null）', () {
      final resolved = resolveCoverUrl('https://img.example.com/a.jpg');
      expect(resolved.url, 'https://img.example.com/a.jpg');
      expect(resolved.headers, isNull);
    });
  });
}
