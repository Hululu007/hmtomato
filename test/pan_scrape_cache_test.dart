// 网盘刮削持久缓存（2026-12-04 报障修复批）：已刮记录
// 必须认住——落盘重启可读回、首载并发不丢记录、上限抬
// 高后大库老记录不被日常淘汰。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';

PanScrapedMeta _meta(String title) => PanScrapedMeta(
  title: title,
  cover: 'https://example.invalid/c.jpg',
  poster: 'https://example.invalid/c.jpg',
  sourceSite: 'local',
);

String _seedJson() => jsonEncode({
  'items': {
    'pan115|old': PanScrapeCacheRecord(
      atMs: 1000,
      identityKey: 'code:OLD-001',
      meta: _meta('老记录'),
      fileName: 'OLD-001.mkv',
    ).toJson(),
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PanScrapePrefsCache 已刮记录认住', () {
    test('落盘重启：新实例按条目键与番号索引都读得回', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final first = PanScrapePrefsCache(nowMs: () => 5000);
      await first.put(
        'pan115|f1',
        'code:SSIS-001',
        _meta('标题'),
        fileName: 'SSIS-001.mkv',
      );

      // 新实例 = 进程重启后第一次读盘。
      final second = PanScrapePrefsCache();
      final byItem = await second.byItem('pan115|f1');
      expect(byItem, isNotNull);
      expect(byItem!.meta?.title, '标题');
      expect(byItem.fileName, 'SSIS-001.mkv');
      final byIdentity = await second.byIdentity('code:SSIS-001');
      expect(byIdentity, isNotNull);
      expect(byIdentity!.meta?.title, '标题');
    });

    test('首载单飞：加载窗口内的并发读写不丢存量记录', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        PanScrapePrefsCache.storageKey: _seedJson(),
      });
      final gate = Completer<void>();
      var providerCalls = 0;
      Future<SharedPreferences> gatedProvider() async {
        providerCalls++;
        // 只把第一次（加载本身）吊在门外：旧实现里并发
        // put 会抢先把半成品整表写回盘、冲掉老记录。
        if (providerCalls == 1) await gate.future;
        return SharedPreferences.getInstance();
      }

      final cache = PanScrapePrefsCache(prefsProvider: gatedProvider);
      final byItemFuture = cache.byItem('pan115|old');
      final putFuture = cache.put(
        'pan115|new',
        'code:NEW-001',
        _meta('新记录'),
        fileName: 'NEW-001.mkv',
      );
      gate.complete();
      final old = await byItemFuture;
      await putFuture;

      expect(old, isNotNull, reason: '加载窗口内读老记录不能误判未刮');
      expect(old!.identityKey, 'code:OLD-001');
      expect(await cache.byItem('pan115|new'), isNotNull);

      // 落盘复核（模拟重启）：两条都必须在盘上。
      final reopened = PanScrapePrefsCache();
      expect(await reopened.byItem('pan115|old'), isNotNull);
      expect(await reopened.byItem('pan115|new'), isNotNull);
    });

    test('安全阀：超过上限仍按最旧淘汰（仅防爆，不日常触发）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      var now = 0;
      final cache = PanScrapePrefsCache(maxEntries: 3, nowMs: () => now);
      for (var i = 1; i <= 4; i++) {
        now = i * 1000;
        await cache.put('k$i', 'code:N-00$i', _meta('t$i'));
      }
      expect(await cache.byItem('k1'), isNull);
      expect(await cache.byItem('k4'), isNotNull);
    });

    test('出厂默认不设上限（0=无限，2026-12-04 用户定版）', () {
      expect(PanScrapeDefaults.settings.maxCacheEntries, 0);
      expect(PanScrapePrefsCache().maxEntries, 0);
    });

    test('无限口径：默认缓存放多少条都不淘汰', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      var now = 0;
      final cache = PanScrapePrefsCache(nowMs: () => now);
      for (var i = 1; i <= 50; i++) {
        now = i * 1000;
        await cache.put('k$i', 'code:N-00$i', _meta('t$i'));
      }
      expect(await cache.byItem('k1'), isNotNull);
      expect(await cache.byItem('k50'), isNotNull);
    });
  });
}
