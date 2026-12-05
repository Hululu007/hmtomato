import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/hongguo_wire.dart';

void main() {
  group('基线与白名单地板', () {
    test('基线合法：field21=369、flags 全零、画像 74332/7.4.3.32', () {
      const base = HongguoWireConfig.baseline;
      expect(base.field21, 369);
      expect(base.flagsHex, '0000000000000000');
      expect(base.flagsBytes, List<int>.filled(8, 0));
      expect(base.isValid, isTrue);
    });

    test('field21：312 在黑名单、越界拒绝', () {
      expect(HongguoWireConfig.validField21(312), isFalse);
      expect(HongguoWireConfig.validField21(369), isTrue);
      expect(HongguoWireConfig.validField21(199), isFalse);
      expect(HongguoWireConfig.validField21(501), isFalse);
    });

    test('version_code 地板：71332（比基线旧）拒绝、74332/74732 通过', () {
      expect(HongguoWireConfig.validVersionCode('71332'), isFalse);
      expect(HongguoWireConfig.validVersionCode('74332'), isTrue);
      expect(HongguoWireConfig.validVersionCode('74732'), isTrue);
      expect(HongguoWireConfig.validVersionCode('80000'), isFalse);
      expect(HongguoWireConfig.validVersionCode('7433'), isFalse);
    });

    test('version_name 只认 7.4+ 系列：7.1.3.32 拒绝', () {
      expect(HongguoWireConfig.validVersionName('7.1.3.32'), isFalse);
      expect(HongguoWireConfig.validVersionName('7.4.3.32'), isTrue);
      expect(HongguoWireConfig.validVersionName('7.4.7.32'), isTrue);
    });

    test('flags：旧值 4480000000000000 在黑名单', () {
      expect(HongguoWireConfig.validFlags('4480000000000000'), isFalse);
      expect(HongguoWireConfig.validFlags('0000000000000000'), isTrue);
      expect(HongguoWireConfig.validFlags('xyz'), isFalse);
    });
  });

  group('updateFromSources 抠常量', () {
    const base = HongguoWireConfig.baseline;

    test('新常量逐项应用', () {
      final result = base.updateFromSources([
        'const val field21 = 400',
        '"version_code" to "74732"\n"version_name" to "7.4.7.32"',
      ]);
      expect(result.changed, isTrue);
      expect(result.config.field21, 400);
      expect(result.config.versionCode, '74732');
      expect(result.config.versionName, '7.4.7.32');
      expect(result.validSeen, 3);
    });

    test('黑名单 field21=312 直接忽略、不降级', () {
      final result = base.updateFromSources(['const val field21 = 312']);
      expect(result.changed, isFalse);
      expect(result.config.field21, 369);
      expect(result.validSeen, 0);
    });

    test('过旧画像整份无可应用项（N3urda 现行 71332/7.1.3.32 实况）', () {
      final result = base.updateFromSources([
        '"version_code" to "71332"\n"version_name" to "7.1.3.32"',
      ]);
      expect(result.changed, isFalse);
      expect(result.validSeen, 0);
      expect(result.config, base);
    });

    test('flags 黑名单忽略、ByteArray(8) 视作全零', () {
      final stale = base.updateFromSources(
          ['val flags = hex("4480000000000000")']);
      expect(stale.changed, isFalse);
      expect(stale.validSeen, 0);
      final zero = base
          .copyWith(flagsHex: '1100000000000000')
          .updateFromSources(['val flags = ByteArray(8)']);
      expect(zero.config.flagsHex, '0000000000000000');
      expect(zero.validSeen, 1);
    });
  });

  group('tryRestore 缓存回读全量复验', () {
    test('往返一致', () {
      final restored =
          HongguoWireConfig.tryRestore(HongguoWireConfig.baseline.encode());
      expect(restored, HongguoWireConfig.baseline);
    });

    test('缓存里 field21=312 回基线值、其余保留', () {
      final raw = HongguoWireConfig.baseline
          .copyWith(field21: 312, versionCode: '74732')
          .encode();
      final restored = HongguoWireConfig.tryRestore(raw);
      expect(restored, isNotNull);
      expect(restored!.field21, 369);
      expect(restored.versionCode, '74732');
    });

    test('缓存里越界 version_code 整份作废', () {
      final raw =
          HongguoWireConfig.baseline.copyWith(versionCode: '71332').encode();
      expect(HongguoWireConfig.tryRestore(raw), isNull);
      expect(HongguoWireConfig.tryRestore('not json'), isNull);
      expect(HongguoWireConfig.tryRestore(null), isNull);
    });
  });

  group('线路解析与合并', () {
    const goodBody = '{"routes":['
        '{"id":"x","host":"api5-normal-sinfonlinec.fqnovel.com",'
        '"path":"/reading/bookapi/video_tab/video_model/v1/"},'
        '{"id":"bad","host":"evil.example.com",'
        '"path":"/reading/bookapi/video_tab/video_model/v1/"}'
        ']}';

    test('只收 fqnovel 域名＋对端点的条目', () {
      final parsed = parseHongguoRoutes(goodBody);
      expect(parsed.length, 1);
      expect(parsed.single.host, 'api5-normal-sinfonlinec.fqnovel.com');
    });

    test('合并恒补回内置基线 A/B、远程删不掉', () {
      final merged = mergeHongguoRoutes(parseHongguoRoutes(goodBody));
      final hosts = [for (final r in merged) r.host];
      expect(hosts, contains(hongguoBaselineHostA));
      expect(hosts, contains(hongguoBaselineHostB));
      expect(merged.length, 3);
      final baselineOnly = mergeHongguoRoutes(const []);
      expect(baselineOnly.length, 2);
    });

    test('纯文本兜底抠端点 URL', () {
      final parsed = parseHongguoRoutes(
          'host = "https://api9.fqnovel.com/reading/bookapi/video_tab/video_model/v1/"');
      expect(parsed.length, 1);
      expect(parsed.single.host, 'api9.fqnovel.com');
    });

    test('内容链 B 优先、账号线 A 优先', () {
      final routes = mergeHongguoRoutes(const []);
      expect(hongguoContentHosts(routes).first, hongguoBaselineHostB);
      expect(hongguoAccountHost(routes), hongguoBaselineHostA);
    });

    test('远程洪水 8 条：我方基线 A/B 不被挤出、恒在表尾', () {
      final remote = [
        for (var i = 1; i <= 8; i++)
          HongguoRoute(
            id: 'r$i',
            host: 'api5-normal-sinfonline$i.fqnovel.com',
            path: hongguoBaselinePath,
          ),
      ];
      final merged = mergeHongguoRoutes(remote);
      expect(merged.length, 8);
      final hosts = [for (final r in merged) r.host];
      expect(hosts, contains(hongguoBaselineHostA));
      expect(hosts, contains(hongguoBaselineHostB));
      // 基线预留名额：远程只占前 6 条，A/B 恒占表尾两条。
      expect(merged[6], hongguoBaselineRoutes[0]);
      expect(merged[7], hongguoBaselineRoutes[1]);
    });

    test('同名不顶替：远程与基线同 host+path 时表里恒是基线本体', () {
      // 今日他的真 routes 就是 A/B 同 host 同 path（仅 id 是他的）：
      // 合并后表里必须是基线条目本体（id 恒 a/b），不是他的副本。
      final remote = [
        HongguoRoute(id: 'x', host: hongguoBaselineHostA, path: hongguoBaselinePath),
        HongguoRoute(id: 'y', host: hongguoBaselineHostB, path: hongguoBaselinePath),
      ];
      final merged = mergeHongguoRoutes(remote);
      expect(merged, hongguoBaselineRoutes);
      expect(merged.map((r) => r.id), ['a', 'b']);
    });

    test('同名不占远程配额：同名 2 条＋新增 6 条仍全进表', () {
      final remote = [
        HongguoRoute(id: 'x', host: hongguoBaselineHostA, path: hongguoBaselinePath),
        HongguoRoute(id: 'y', host: hongguoBaselineHostB, path: hongguoBaselinePath),
        for (var i = 1; i <= 6; i++)
          HongguoRoute(
            id: 'r$i',
            host: 'api5-normal-sinfonline$i.fqnovel.com',
            path: hongguoBaselinePath,
          ),
      ];
      final merged = mergeHongguoRoutes(remote);
      expect(merged.length, 8);
      expect(merged[6], hongguoBaselineRoutes[0]);
      expect(merged[7], hongguoBaselineRoutes[1]);
    });

    test('他的线路占满前排时：我方线路仍逐条可被选中', () {
      final remote = [
        for (var i = 1; i <= 4; i++)
          HongguoRoute(
            id: 'r$i',
            host: 'api5-normal-sinfonline$i.fqnovel.com',
            path: hongguoBaselinePath,
          ),
      ];
      final merged = mergeHongguoRoutes(remote);
      // 内容链候选含我方 B 且 B 恒首选（改造前内容链主用即 B）。
      expect(hongguoContentHosts(merged).first, hongguoBaselineHostB);
      expect(hongguoContentHosts(merged), contains(hongguoBaselineHostA));
      // 账号线恒选中我方 A（改造前账号线基址即 A）。
      expect(hongguoAccountHost(merged), hongguoBaselineHostA);
    });
  });

  group('UA 改写', () {
    const ua =
        'com.phoenix.read/74332 (Linux; U; Android 16; zh_CN; 25053RT47C; Build/XYZ)';

    test('档案池身份改版本/系统/机型段', () {
      final wire = HongguoWireConfig.baseline.copyWith(
        versionCode: '74732',
        osVersion: '15',
        deviceType: '25000RT47C',
      );
      final out = hongguoWireUserAgent(ua, wire, poolDevice: true);
      expect(out, contains('com.phoenix.read/74732'));
      expect(out, contains('Android 15'));
      expect(out, contains('25000RT47C'));
    });

    test('真机身份不改机型段', () {
      final wire =
          HongguoWireConfig.baseline.copyWith(deviceType: '25000RT47C');
      final out = hongguoWireUserAgent(ua, wire, poolDevice: false);
      expect(out, contains('25053RT47C'));
    });
  });
}
