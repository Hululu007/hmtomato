import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/fxp/plugin_market_store.dart';

/// 2026-12-08：影视区站点剥离到插件市场后，市场里多了一种「站点合集包」
/// （`sitemod`）。这里钉住条目判定与装载口径——市场列表要能把它算成
/// 「可安装」，否则用户点进去只看到「这类插件本版没有对应的运行入口」。
void main() {
  MarketPluginEntry entry({
    String id = 'com.fanren.plugin.sitemod.filmsites',
    String format = 'sitemod',
    String url = 'packages/film-sites-sitemod-1.0.2.zip',
    String category = '影视',
  }) => MarketPluginEntry.fromJson({
    'pluginId': id,
    'name': '影视站点合集',
    'version': '1.0.2',
    'url': url,
    'format': format,
    'sha256': 'a' * 64,
    'size': 2706,
    'stations': 165,
    'category': category,
  })!;

  test('站点合集包（sitemod）算可安装，不被当成 idj 文本包', () {
    final e = entry();
    expect(e.isSiteModule, isTrue);
    expect(e.isIdj, isFalse);
    expect(e.isFxp, isFalse);
    expect(e.installable, isTrue, reason: '可安装才不会被市场灰掉');
    expect(e.unsupportedReason, isEmpty);
  });

  test('格式字段缺省时按 url 后缀认站点合集包', () {
    final e = entry(format: '', url: 'packages/x.sitemod.zip');
    expect(e.isSiteModule, isTrue);
    expect(e.installable, isTrue);
  });

  test('普通 fxp1 包判定不变', () {
    final e = entry(
      id: 'com.fanren.plugin.py.changzhangzy',
      format: 'fxp1',
      url: 'packages/changzhangzy.exe',
    );
    expect(e.isSiteModule, isFalse);
    expect(e.isFxp, isTrue);
    expect(e.installable, isTrue);
  });
}
