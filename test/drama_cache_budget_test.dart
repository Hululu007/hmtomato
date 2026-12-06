// 短剧离线缓存仓预算清扫（2026-12-06 按需化批）：1GB 总量预算
// （自动缓存＋手动下载同仓同账），启动时按入库时间先旧后新
// 淘汰到预算内。计划是纯函数单测，落盘清扫对真 Hive 仓验。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:fqapp/services/drama_cache_preferences.dart';
import 'package:fqapp/services/drama_download_store.dart';
import 'package:fqapp/services/secure_key_provider.dart';

CachedEpisode _ep(
  String itemId, {
  required int bytes,
  required int cachedAt,
  bool auto = false,
}) => CachedEpisode(
  seriesId: 'series-$itemId',
  itemId: itemId,
  title: itemId,
  index: 0,
  keyHex: '',
  height: 720,
  variantName: '720P',
  bytes: bytes,
  filePath: '/tmp/$itemId.mp4',
  cachedAt: cachedAt,
  auto: auto,
);

void main() {
  group('planDramaCacheEvictions（淘汰计划）', () {
    test('预算内：空计划（反例）', () {
      final plan = planDramaCacheEvictions([
        _ep('a', bytes: 400, cachedAt: 100),
        _ep('b', bytes: 400, cachedAt: 200),
      ], 1000);
      expect(plan, isEmpty);
    });

    test('恰好等于预算：空计划（边界）', () {
      final plan = planDramaCacheEvictions([
        _ep('a', bytes: 500, cachedAt: 100),
        _ep('b', bytes: 500, cachedAt: 200),
      ], 1000);
      expect(plan, isEmpty);
    });

    test('超预算：按入库时间从最旧删到预算内为止', () {
      final plan = planDramaCacheEvictions([
        _ep('new', bytes: 400, cachedAt: 300),
        _ep('old', bytes: 400, cachedAt: 100),
        _ep('mid', bytes: 400, cachedAt: 200),
      ], 1000);
      // 总量 1200，删最旧一集（400）即回到 800 ≤ 1000，只删一集。
      expect(plan, ['old']);
    });

    test('手动下载与自动缓存同账：混仓一起算、一起挑', () {
      final plan = planDramaCacheEvictions([
        _ep('manual-old', bytes: 600, cachedAt: 100),
        _ep('auto-new', bytes: 600, cachedAt: 200, auto: true),
      ], 1000);
      // 两边合计 1200 超预算；最旧的是手动那集，照样进计划——
      // 预算是仓的预算，不分来源。
      expect(plan, ['manual-old']);
    });

    test('单集就超预算：删到空仓为止', () {
      final plan = planDramaCacheEvictions([
        _ep('huge', bytes: 5000, cachedAt: 100),
      ], 1000);
      expect(plan, ['huge']);
    });
  });

  group('HiveDramaDownloadStore.enforceBudget（真仓清扫）', () {
    late Directory temp;
    late Directory videoDir;
    late HiveDramaDownloadStore store;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('fqapp-drama-budget-');
      Hive.init(temp.path);
      videoDir = Directory('${temp.path}${Platform.pathSeparator}offline-video')
        ..createSync();
      store = HiveDramaDownloadStore(
        keys: SecureKeyProvider(storage: InMemorySecureKeyStorage()),
        directoryResolver: () async => temp,
      );
      await store.warmUp();
    });

    tearDown(() async {
      await Hive.close();
      try {
        await Hive.deleteBoxFromDisk('drama_download_v1');
      } catch (_) {}
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });

    Future<void> save(String itemId, int bytes, int cachedAt) async {
      final path = '${videoDir.path}${Platform.pathSeparator}$itemId.mp4';
      File(path).writeAsBytesSync(List.filled(bytes, 1));
      await store.saveEpisode(
        CachedEpisode(
          seriesId: 'series1',
          itemId: itemId,
          title: itemId,
          index: 0,
          keyHex: '0102',
          height: 720,
          variantName: '720P',
          bytes: bytes,
          filePath: path,
          cachedAt: cachedAt,
        ),
      );
    }

    test('超预算：最旧先删、文件一并删、总量回到预算内', () async {
      await save('ep-old', 400, 100);
      await save('ep-mid', 400, 200);
      await save('ep-new', 400, 300);
      final removed = await store.enforceBudget(budgetBytes: 1000);
      expect(removed, 1);
      expect(await store.isDownloaded('ep-old'), isFalse);
      expect(await store.isDownloaded('ep-mid'), isTrue);
      expect(await store.isDownloaded('ep-new'), isTrue);
      expect(await store.totalBytes(), 800);
      expect(
        File('${videoDir.path}${Platform.pathSeparator}ep-old.mp4').existsSync(),
        isFalse,
      );
    });

    test('预算内：不动任何集（反例）', () async {
      await save('ep1', 300, 100);
      await save('ep2', 300, 200);
      final removed = await store.enforceBudget(budgetBytes: 1000);
      expect(removed, 0);
      expect(await store.totalBytes(), 600);
    });

    test('默认预算就是偏好里的 1GB 常量', () {
      expect(
        DramaCachePreferences.totalBudgetBytes,
        1024 * 1024 * 1024,
      );
    });
  });
}
