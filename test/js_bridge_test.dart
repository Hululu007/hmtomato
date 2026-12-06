import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('JS 驱动脚本：按操作拼函数调用，参数做 JSON 编码', () {
    final driver = buildJsDriverScript(
      script: 'function homeContent(){return {class:[],list:[]};}',
      operation: 'category',
      tid: '1',
      page: 2,
    );
    expect(driver, contains('homeContent'));
    expect(driver, contains('fn("1", 2, false, {})'));
    expect(driver, contains('categoryContent'));
  });

  test('JS 驱动脚本：注入参数转义，不被引号打断', () {
    final driver = buildJsDriverScript(
      script: '',
      operation: 'search',
      query: 'a"b\\c',
      page: 1,
    );
    expect(driver, contains(r'fn("a\"b\\c", false, 1)'));
  });

  test('JS 结果解析：对象、列表与文本结果', () {
    expect(
      parseJsEvalResult('{"ok":true,"result":{"list":[]}}'),
      {'list': []},
    );
    expect(
      parseJsEvalResult('{"ok":true,"result":[{"vod_id":"1"}]}'),
      {
        'list': [
          {'vod_id': '1'},
        ],
      },
    );
    expect(
      parseJsEvalResult('{"ok":true,"result":"{\\"list\\":[]}"}'),
      {'list': []},
    );
    expect(
      () => parseJsEvalResult('{"ok":false,"error":"boom"}'),
      throwsStateError,
    );
    expect(
      () => parseJsEvalResult('{"ok":true,"result":"plain"}'),
      throwsStateError,
    );
  });

  test('JS 驱动脚本：不支持的操作抛错', () {
    expect(
      () => buildJsDriverScript(script: '', operation: 'bogus'),
      throwsStateError,
    );
  });

  test('JS 驱动脚本：本地代理操作调 localProxy，查询参数整包传过去', () {
    final driver = buildJsDriverScript(
      script: '',
      operation: 'proxy',
      params: {'do': 'play', 'id': '1'},
    );
    expect(driver, contains('localProxy'));
    expect(driver, contains('fn({"do":"play","id":"1"})'));
    expect(driver, contains("['proxy']"));
  });

  // status 假绿回归（2026-12-06 真机定根）：原生侧只验 .so 可加载就
  // 报可用，JNI 符号错位时 eval 全灭而 status 恒绿。下面用 mock 通道
  // 模拟坏桥/假执行器：只要真求值探针不过，status 必须报不可用。
  group('JS 桥 status 真求值探针', () {
    const channel = MethodChannel('juhe/quickjs');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void mockBridge({required Object? Function(MethodCall call) handler}) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        final value = handler(call);
        return value;
      });
    }

    setUp(() {
      JsBridge.debugProbeOnNonAndroid = true;
      JsBridge.resetStatusCacheForTest();
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      JsBridge.debugProbeOnNonAndroid = false;
      JsBridge.resetStatusCacheForTest();
    });

    test('坏桥：status 报可用但 eval 抛错（符号错位形态）→ 不可用', () async {
      mockBridge(
        handler: (call) {
          if (call.method == 'status') {
            return '{"available":true,"engine":"QuickJS 2024-01-13"}';
          }
          throw PlatformException(
            code: 'quickjs_error',
            message: 'UnsatisfiedLinkError: nativeEval',
          );
        },
      );
      final status = await JsBridge.status(force: true);
      expect(status.available, isFalse);
      expect(status.detail, '桥求值探针未通过');
    });

    test('假执行器：eval 回 ok:false → 不可用', () async {
      mockBridge(
        handler: (call) {
          if (call.method == 'status') {
            return '{"available":true,"engine":"QuickJS 2024-01-13"}';
          }
          return '{"ok":false,"error":"boom"}';
        },
      );
      final status = await JsBridge.status(force: true);
      expect(status.available, isFalse);
      expect(status.detail, '桥求值探针未通过');
    });

    test('假执行器：eval 回 ok:true 但结果不符 → 不可用', () async {
      mockBridge(
        handler: (call) {
          if (call.method == 'status') {
            return '{"available":true,"engine":"QuickJS 2024-01-13"}';
          }
          return '{"ok":true,"result":2}';
        },
      );
      final status = await JsBridge.status(force: true);
      expect(status.available, isFalse);
      expect(status.detail, '桥求值探针未通过');
    });

    test('真桥：eval 回探针信封 → 可用', () async {
      mockBridge(
        handler: (call) {
          if (call.method == 'status') {
            return '{"available":true,"engine":"QuickJS 2024-01-13"}';
          }
          expect(call.method, 'eval');
          final args = call.arguments as Map;
          expect(args['script'], 'setResult(1)');
          return '{"ok":true,"result":1}';
        },
      );
      final status = await JsBridge.status(force: true);
      expect(status.available, isTrue);
    });

    test('status 本身报不可用 → 不发探针、直接不可用', () async {
      var evalCalls = 0;
      mockBridge(
        handler: (call) {
          if (call.method == 'status') return '{"available":false,"engine":""}';
          evalCalls++;
          return '{"ok":true,"result":1}';
        },
      );
      final status = await JsBridge.status(force: true);
      expect(status.available, isFalse);
      expect(evalCalls, 0);
    });
  });
}
