import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/hongguo_route_sync.dart';
import 'package:fqapp/services/hongguo_wire.dart';

const _routesBody = '{"updatedAt":1,"routes":['
    '{"id":"c","host":"api5-normal-sinfonlinec.fqnovel.com",'
    '"path":"/reading/bookapi/video_tab/video_model/v1/"}'
    ']}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var fakeNow = DateTime(2026, 12, 5, 20, 0);

  HongguoRouteSync buildSync(http.Client client) => HongguoRouteSync(
        client: client,
        now: () => fakeNow,
        prefsLoader: SharedPreferences.getInstance,
      );

  setUp(() {
    fakeNow = DateTime(2026, 12, 5, 20, 0);
    HongguoWire.reset();
    HongguoRoutes.reset();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    HongguoWire.reset();
    HongguoRoutes.reset();
  });

  group('线路通道回落链', () {
    test('加速1/2 失败后直连成功：线路换上、来源记直连、落盘', () async {
      var routeCalls = 0;
      final client = MockClient((request) async {
        final url = request.url.toString();
        // 只数线路通道的请求（协议通道同 refresh 并发、另计）。
        if (url.contains('TV/ck/routes.json')) routeCalls++;
        if (url.contains('gh-proxy')) {
          return http.Response('nope', 502);
        }
        if (url == HongguoRouteSync.routesJsonUrl) {
          return http.Response(_routesBody, 200);
        }
        return http.Response('', 404);
      });
      final sync = buildSync(client);
      await sync.refresh(force: true);
      final hosts = [for (final r in HongguoRoutes.current) r.host];
      expect(hosts.first, 'api5-normal-sinfonlinec.fqnovel.com');
      expect(hosts, contains(hongguoBaselineHostA));
      expect(hosts, contains(hongguoBaselineHostB));
      expect(routeCalls, 3);
      final status = await sync.status();
      expect(status.routesSource, '直连');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('hongguo_routes_v1'), isNotNull);
    });

    test('全源失败：不抛、线路保持基线', () async {
      final client = MockClient((request) async {
        throw http.ClientException('down');
      });
      final sync = buildSync(client);
      await sync.refresh(force: true);
      expect(HongguoRoutes.current, hongguoBaselineRoutes);
    });

    test('他的 routes 全挂：我方线路逐条仍可达可被选中', () async {
      final client = MockClient((request) async {
        throw http.ClientException('down');
      });
      final sync = buildSync(client);
      await sync.refresh(force: true);
      // 当前表就是我方基线两条，一条不少。
      expect(HongguoRoutes.current, hongguoBaselineRoutes);
      // 内容链逐条可达：B 首选、A 在候选内（与改造前主用/转移一致）。
      expect(hongguoContentHosts().first, hongguoBaselineHostB);
      expect(hongguoContentHosts(), contains(hongguoBaselineHostA));
      // 账号线选中我方 A。
      expect(hongguoAccountHost(), hongguoBaselineHostA);
    });

    test('回了假线路（非 fqnovel 域名）：不采纳、保持基线', () async {
      final client = MockClient((request) async {
        if (request.url.toString().contains('routes')) {
          return http.Response(
            '{"routes":[{"id":"e","host":"evil.example.com",'
            '"path":"/reading/bookapi/video_tab/video_model/v1/"}]}',
            200,
          );
        }
        return http.Response('', 404);
      });
      final sync = buildSync(client);
      await sync.refresh(force: true);
      expect(HongguoRoutes.current, hongguoBaselineRoutes);
    });
  });

  group('节流', () {
    test('10 分钟内第二次补拉零请求、force 跳过节流', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('', 404);
      });
      final sync = buildSync(client);
      await sync.refresh();
      final afterFirst = calls;
      expect(afterFirst, greaterThan(0));
      await sync.refresh();
      expect(calls, afterFirst);
      fakeNow = fakeNow.add(const Duration(minutes: 11));
      await sync.refresh();
      expect(calls, greaterThan(afterFirst));
    });
  });

  group('协议通道', () {
    MockClient protocolClient(String v5Body) => MockClient((request) async {
          final url = request.url.toString();
          if (url.contains('V5Constants')) return http.Response(v5Body, 200);
          return http.Response('', 404);
        });

    test('远程新常量应用并落盘', () async {
      final sync = buildSync(protocolClient(
        'const val field21 = 400\n'
        '"version_code" to "74732"\n"version_name" to "7.4.7.32"',
      ));
      await sync.refresh(force: true);
      expect(HongguoWire.current.field21, 400);
      expect(HongguoWire.current.versionCode, '74732');
      final prefs = await SharedPreferences.getInstance();
      final cached = HongguoWireConfig.tryRestore(
          prefs.getString('hongguo_wire_v1'));
      expect(cached?.field21, 400);
      final status = await sync.status();
      expect(status.wireSource, '远程同步（N3urda）');
      expect(status.wireResult, '已应用远程参数');
    });

    test('远程过旧常量（71332 一套）：基线不动、结果如实报无可应用项', () async {
      final sync = buildSync(protocolClient(
        '"version_code" to "71332"\n"version_name" to "7.1.3.32"',
      ));
      await sync.refresh(force: true);
      expect(HongguoWire.current, HongguoWireConfig.baseline);
      final status = await sync.status();
      expect(status.wireResult, contains('无可应用'));
      expect(status.wireSource, '内置基线（已与远程校验）');
    });

    test('远程黑名单 field21=312：不降级', () async {
      final sync = buildSync(protocolClient('const val field21 = 312'));
      await sync.refresh(force: true);
      expect(HongguoWire.current.field21, 369);
    });
  });

  group('启动装载', () {
    test('缓存回读：wire 与线路都装上、不发请求', () async {
      SharedPreferences.setMockInitialValues({
        'hongguo_wire_v1': HongguoWireConfig.baseline
            .copyWith(field21: 400)
            .encode(),
        'hongguo_routes_v1': jsonEncode({
          'routes': [
            {
              'id': 'c',
              'host': 'api5-normal-sinfonlinec.fqnovel.com',
              'path': '/reading/bookapi/video_tab/video_model/v1/',
            },
          ],
        }),
      });
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('', 404);
      });
      final sync = buildSync(client);
      await sync.ensureInitialized();
      expect(HongguoWire.current.field21, 400);
      expect(HongguoRoutes.current.first.host,
          'api5-normal-sinfonlinec.fqnovel.com');
      expect(calls, 0);
    });

    test('缓存被篡改（wire 越界）：整份作废回基线、不抛', () async {
      SharedPreferences.setMockInitialValues({
        'hongguo_wire_v1': HongguoWireConfig.baseline
            .copyWith(versionCode: '71332')
            .encode(),
        'hongguo_routes_v1': '{"routes":[]}',
      });
      final sync = buildSync(MockClient((_) async => http.Response('', 404)));
      await sync.ensureInitialized();
      expect(HongguoWire.current, HongguoWireConfig.baseline);
    });
  });

  group('首用触发（2026-12-06 按需化：冷启不拉）', () {
    test('冷启装载零请求：缓存为空也不补拉、线路保持基线', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_routesBody, 200);
      });
      final sync = buildSync(client);
      await sync.ensureInitialized();
      expect(calls, 0);
      expect(HongguoRoutes.current, hongguoBaselineRoutes);
    });

    test('首次进红果才同步：onFirstUse 触发补拉、重复调用不重复拉', () async {
      var routeCalls = 0;
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('TV/ck/routes.json')) routeCalls++;
        if (url.contains('gh-proxy')) return http.Response('nope', 502);
        if (url == HongguoRouteSync.routesJsonUrl) {
          return http.Response(_routesBody, 200);
        }
        return http.Response('', 404);
      });
      final sync = buildSync(client);
      await sync.ensureInitialized();
      expect(routeCalls, 0);
      sync.onFirstUse();
      // onFirstUse 是不阻塞触发：泵微任务等补拉落定。
      for (var i = 0; i < 100 && routeCalls == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(routeCalls, greaterThan(0));
      expect(
        HongguoRoutes.current.first.host,
        'api5-normal-sinfonlinec.fqnovel.com',
      );
      final afterFirst = routeCalls;
      sync.onFirstUse();
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(routeCalls, afterFirst);
    });
  });
}
