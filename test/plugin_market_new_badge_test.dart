import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';

MarketPluginEntry entry({
  required String id,
  String name = '',
  String version = '1.0.0',
  String updatedAt = '',
  String category = '影视',
}) => MarketPluginEntry(
  pluginId: id,
  name: name.isEmpty ? id : name,
  version: version,
  url: 'packages/$id.zip',
  format: 'sitemod',
  sha256: '',
  size: 0,
  stations: 1,
  category: category,
  updatedAt: updatedAt,
);

void main() {
  final now = DateTime(2026, 12, 9, 12);

  test('版本比较按段比数字', () {
    expect(compareMarketVersions('1.0.34', '1.0.9'), greaterThan(0));
    expect(compareMarketVersions('v2.0', '2.0.0'), 0);
    expect(compareMarketVersions('1.0.0', '1.0.1'), lessThan(0));
  });

  test('已装可更新判定', () {
    final e = entry(id: 'a', version: '1.0.34');
    expect(marketHasUpdate(e, '1.0.33'), isTrue);
    expect(marketHasUpdate(e, '1.0.34'), isFalse);
    expect(marketHasUpdate(e, null), isFalse);
    expect(marketHasUpdate(e, ''), isFalse);
  });

  test('新标签：近期更新或可更新才挂，旧条目不挂', () {
    expect(
      marketIsNew(entry(id: 'a', updatedAt: '2026-12-09'), now: now),
      isTrue,
    );
    expect(
      marketIsNew(entry(id: 'b', updatedAt: '2026-11-26'), now: now),
      isTrue,
      reason: '14 天窗口内',
    );
    expect(
      marketIsNew(entry(id: 'c', updatedAt: '2026-11-20'), now: now),
      isFalse,
    );
    expect(marketIsNew(entry(id: 'd', updatedAt: ''), now: now), isFalse);
    expect(
      marketIsNew(entry(id: 'e', updatedAt: '坏日期'), now: now),
      isFalse,
    );
    // 日期旧但已装有新版：照样挂新。
    expect(
      marketIsNew(
        entry(id: 'f', version: '2.0.0', updatedAt: '2026-01-01'),
        installedVersion: '1.0.0',
        now: now,
      ),
      isTrue,
    );
  });

  test('排序：可更新置顶，其余最近更新在前，无日期沉底', () {
    final old = entry(id: 'old', updatedAt: '2026-11-01');
    final fresh = entry(id: 'fresh', updatedAt: '2026-12-09');
    final mid = entry(id: 'mid', updatedAt: '2026-12-01');
    final nodate = entry(id: 'nodate');
    final updatable = entry(
      id: 'up',
      version: '2.0.0',
      updatedAt: '2026-10-01',
    );
    final sorted = sortMarketEntries(
      [old, nodate, mid, updatable, fresh],
      installed: const {'up': '1.0.0'},
    );
    expect(
      sorted.map((e) => e.pluginId).toList(),
      ['up', 'fresh', 'mid', 'old', 'nodate'],
    );
  });

  test('分类筛选后同口径排序', () {
    final entries = [
      entry(id: 'a', category: '影视', updatedAt: '2026-12-01'),
      entry(id: 'b', category: '短剧', updatedAt: '2026-12-09'),
      entry(id: 'c', category: '影视', updatedAt: '2026-12-08'),
    ];
    final film = sortMarketEntries(
      entries.where((e) => e.category == '影视'),
    );
    expect(film.map((e) => e.pluginId).toList(), ['c', 'a']);
  });
}
