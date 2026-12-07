import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 海阔小程序 API 与官方 8.83 的短名对齐（2026-12-07）。
///
/// 背景：官方的 155 个 JS API 里，`fcbw`（真 WebView 取整页）和 `ewr`
/// （WebView 里反复执行规则取非空值）是规则用来过盾、取动态 Cookie 的
/// 主力通道，规则里写的都是短名。我们以前只导出了长名
/// `fetchCodeByWebView`，规则一写 `fcbw(...)` 就是 ReferenceError，
/// 整条规则直接死。
///
/// 这个测试钉住三件事：短名导出、长名兼容、两个函数都真的在 prelude 里
/// 有实现（不是只有个名字）。
void main() {
  late String prelude;

  setUpAll(() {
    prelude = File('lib/hiker/haikuo_runtime_html.dart').readAsStringSync();
  });

  test('fcbw / fetchCodeByWebView 两个名字都导出', () {
    expect(
      prelude,
      contains('fetchCodeByWebView: fetchCodeByWebView, fcbw: fetchCodeByWebView'),
      reason: '规则用短名 fcbw 时必须能找到实现',
    );
  });

  test('ewr / executeWebRule 两个名字都导出', () {
    expect(
      prelude,
      contains('executeWebRule: executeWebRule, ewr: executeWebRule'),
      reason: '规则用短名 ewr 时必须能找到实现',
    );
  });

  test('executeWebRule 有真实实现：就地求值 + 走 /__webrule 两条路', () {
    expect(prelude, contains('function executeWebRule(url, rule, options)'));
    // 没给 url 时规则就在本页 WebView 里跑（宿主本身就是 WebView）。
    expect(prelude, contains('var v = evalJsValue(expr'));
    // 给了 url 时开隐藏 WebView，由原生侧轮询执行。
    expect(prelude, contains("'/__webrule'"));
  });

  test('原生侧有 /__webrule 端点与执行器', () {
    final runner = File('lib/hiker/haikuo_runner_page.dart').readAsStringSync();
    expect(runner, contains("request.uri.path == '/__webrule'"));
    expect(runner, contains('Future<void> _handleWebRule(HttpRequest request)'));
    expect(runner, contains('Future<String> _execRuleByWebView(Map payload)'));
    // 与 fcbw 共用同一条隐藏 WebView 槽位，连写几个 ewr 不会互相踩。
    expect(runner, contains('_webviewFetchController = controller'));
  });

  test('ewr 只在拿到非空结果时返回，空结果继续轮询', () {
    final runner = File('lib/hiker/haikuo_runner_page.dart').readAsStringSync();
    expect(runner, contains('while (DateTime.now().isBefore(deadline))'));
    expect(runner, contains("if (v.isNotEmpty) return v;"));
  });
}
