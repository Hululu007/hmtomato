/// 女优名文件夹仍未识别定根批（2026-12-11 17:56 用户报障），
/// 12.87 换基 79 适配版。
///
/// 79 适配说明（先读 79 代码后定）：
/// - 79 没有 12.83 的女优分型（无 PanScrapeKind.actress、无
///   pan_scrape_actress.dart、无 PanActressNameMatcher），原批
///   的队列层 12 女优夹用例与女优名复核用例在 79 上跑不起来，
///   不搬——等一组把女优分型搬到 79 后再补这组用例。
/// - 搬的部分：① 已办指纹账的识别代际戳
///   （kPanScrapeRecognitionEpoch）：79 的旧账（无 epoch 键）
///   读作 0，restore 时整批失效、下一轮重喂一次；② 换库后负
///   缓存复核的番号口径：库换过时只重查 local 适配器，命中
///   回正、查不到认旧负、不走在线。
/// - 探针：79 没有 12.84 的 filmDbFileSignature，生产缺省
///   直接比工作库文件 mtime（File.stat），同口径。
/// - 合入时补记：一组已把女优分型搬到 79，女优名复核用例
///   （4 项）随之补回，生产侧复核也按 8407666 原版全搬
///   （女优名本地路＋番号 local 适配器路，探针改用已入树
///   的 filmDbFileSignature）。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/pan_scrape_actress.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_ad_disposal.dart';
import 'package:fqapp/cloud_drive/pan_scrape_auto_queue.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';

Future<void> settle([int turns = 80]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// 试验台明确开刮削：生产默认是关（2026-12-11 手动启动批），
/// 试验台不跟默认走（同 manual_start 批的 opt-in 口径）。
PanScrapeSettings _testSettings() =>
    PanScrapeDefaults.settings.copyWith(autoScrape: true);

/// 队列试验台的链：fake 站进各链（生产默认链里没有 fake，
/// 不配链适配器一次也调不到）。
PanScrapeSettings _rigSettings() {
  final d = PanScrapeDefaults.settings;
  return PanScrapeSettings(
    autoScrape: true,
    adultChainEnabled: d.adultChainEnabled,
    chains: const {
      'coded': ['fake'],
      'uncensored': ['fake'],
      'fc2': ['fake'],
      'cid': ['fake'],
      'film': ['fake'],
      'domestic': ['fake'],
    },
    enabledSites: const {'fake'},
    fieldPriority: d.fieldPriority,
    siteRate: const {
      'fake': (minInterval: Duration.zero, maxRetries: 0),
    },
    successNeedsCoverAndTitle: d.successNeedsCoverAndTitle,
    preferHdCover: d.preferHdCover,
    preferVerticalPoster: d.preferVerticalPoster,
    cacheTtl: d.cacheTtl,
    negativeCacheTtl: d.negativeCacheTtl,
    maxCacheEntries: d.maxCacheEntries,
    concurrency: d.concurrency,
    perPageCap: d.perPageCap,
    tmdbLanguage: d.tmdbLanguage,
    javdbCookie: d.javdbCookie,
    javdbImageCdnRewrite: d.javdbImageCdnRewrite,
    enabledCategories: d.enabledCategories,
    archiveViewEnabled: d.archiveViewEnabled,
    realMoveEnabled: d.realMoveEnabled,
  );
}

CloudDriveFile _file(String id, String name) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: false,
  kind: CloudFileKind.video,
  sizeBytes: 100,
  modifiedMs: 1,
);

/// 本地番号适配器假件：SAME-044 命中、其余查不到。
class _LocalHitAdapter extends PanScrapeAdapter {
  var calls = 0;

  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['local']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    calls++;
    if (ctx.identity.code == 'SAME-044') {
      return const PanScrapedMeta(
        title: 'SAME-044 作品',
        cover: 'https://example.invalid/same044.jpg',
        code: 'SAME-044',
        sourceSite: 'local',
      );
    }
    return null;
  }
}

/// 什么都不命中的站假件（影视链调用计数用）。
class _NullAdapter extends PanScrapeAdapter {
  var calls = 0;

  @override
  PanScrapeSiteSpec get spec => const PanScrapeSiteSpec(
    id: 'tmdb',
    name: '假 TMDB',
    kinds: {PanScrapeKind.film},
    fields: {'title', 'cover'},
    method: 'api',
  );

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    calls++;
    return null;
  }
}

class _FakeAdapter extends PanScrapeAdapter {
  PanScrapedMeta? Function(String code)? impl;
  int calls = 0;

  @override
  PanScrapeSiteSpec get spec => const PanScrapeSiteSpec(
    id: 'fake',
    name: '假站',
    kinds: {
      PanScrapeKind.coded,
      PanScrapeKind.uncensored,
      PanScrapeKind.fc2,
      PanScrapeKind.cid,
      PanScrapeKind.film,
      PanScrapeKind.domestic,
    },
    fields: {'title', 'cover'},
    method: 'api',
  );

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    calls++;
    return impl?.call(ctx.identity.code ?? '');
  }
}

const _metaV1 = PanScrapedMeta(
  title: '刮到的标题',
  cover: 'https://img.example/cover.jpg',
  code: 'IPX-123',
  sourceSite: 'fake',
);

void main() {
  group('识别代际戳：旧已办账失效', () {
    test('Prefs store：落盘写当代际戳，旧账（无 epoch 键）读作 0', () async {
      SharedPreferences.setMockInitialValues({});
      final store = PanAutoQueuePrefsStore();
      await store.save(
        pending: const [],
        disposals: const [],
        organizes: const [],
        done: const {'k': 'v'},
      );
      final loaded = await store.load();
      expect(loaded.epoch, kPanScrapeRecognitionEpoch);
      expect(loaded.done, {'k': 'v'});
      // 模拟 12.79 及以前的旧账：手写一条没有 epoch 键的 JSON。
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        PanAutoQueuePrefsStore.storageKey,
        jsonEncode({'done': {'k': 'v'}}),
      );
      final old = await store.load();
      expect(old.epoch, 0);
      expect(old.done, {'k': 'v'});
    });

    test('内存 store：save 写当代际，load 原样读回', () async {
      final store = PanAutoQueueMemoryStore();
      store.savedEpoch = 0;
      store.savedDone = {'k': 'v'};
      expect((await store.load()).epoch, 0);
      await store.save(
        pending: const [],
        disposals: const [],
        organizes: const [],
        done: const {'k': 'v'},
      );
      final loaded = await store.load();
      expect(loaded.epoch, kPanScrapeRecognitionEpoch);
      expect(loaded.done, {'k': 'v'});
    });
  });

  group('队列层：旧账代际失效重喂一次（番号件）', () {
    PanScrapeAutoQueue buildQueue({
      required PanAutoQueueMemoryStore stateStore,
      required _FakeAdapter adapter,
      required PanScrapeMemoryCache cache,
    }) {
      final service = PanScrapeService(
        settings: _rigSettings(),
        adapters: {'fake': adapter},
        cache: cache,
        sleeper: (_) async {},
        nowMs: () => 1000000,
      );
      return PanScrapeAutoQueue(
        service: service,
        lister: (providerId, folderId, page) async {
          if (folderId != 'root') {
            return (files: const <CloudDriveFile>[], hasMore: false);
          }
          return (
            files: <CloudDriveFile>[_file('f1', 'IPX-123.mp4')],
            hasMore: false,
          );
        },
        rootFolderIdOf: (_) => 'root',
        disposalStore: PanAdDisposalMemoryStore(),
        stateStore: stateStore,
        adMover: ({required providerId, required fileId}) async => true,
        adRestorer:
            ({
              required providerId,
              required fileId,
              required targetFolderId,
            }) async => true,
        sleeper: (_) async {},
        nowMs: () => 1000000,
        backoffs: const [
          Duration(milliseconds: 10),
          Duration(milliseconds: 20),
        ],
        pageDelay: Duration.zero,
        pageRetryDelay: Duration.zero,
      );
    }

    test('旧账（epoch 0）：已办指纹失效，条目重喂、链再跑一次', () async {
      final cache = PanScrapeMemoryCache(nowMs: () => 1000000);
      final stateStore = PanAutoQueueMemoryStore();
      stateStore.savedEpoch = 0;
      final file = _file('f1', 'IPX-123.mp4');
      stateStore.savedDone[panAutoItemKey('pan115', 'f1')] =
          panAutoFingerprint('pan115', file);
      final adapter = _FakeAdapter()..impl = (_) => _metaV1;
      final queue = buildQueue(
        stateStore: stateStore,
        adapter: adapter,
        cache: cache,
      );
      await queue.restore();
      queue.onLoggedInProviders({'pan115'});
      await settle();
      expect(adapter.calls, 1);
      expect(
        (await cache.byItem(panAutoItemKey('pan115', 'f1')))?.meta?.title,
        '刮到的标题',
      );
    });

    test('同代账（epoch 当前）：旧账认住，条目不再重喂', () async {
      final cache = PanScrapeMemoryCache(nowMs: () => 1000000);
      final stateStore = PanAutoQueueMemoryStore();
      stateStore.savedEpoch = kPanScrapeRecognitionEpoch;
      final file = _file('f1', 'IPX-123.mp4');
      stateStore.savedDone[panAutoItemKey('pan115', 'f1')] =
          panAutoFingerprint('pan115', file);
      final adapter = _FakeAdapter()..impl = (_) => _metaV1;
      final queue = buildQueue(
        stateStore: stateStore,
        adapter: adapter,
        cache: cache,
      );
      await queue.restore();
      queue.onLoggedInProviders({'pan115'});
      await settle();
      expect(adapter.calls, 0);
    });
  });

  group('换库后负缓存复核：本地优先', () {
    const fixedNow = 2000000;
    late PanScrapeMemoryCache cache;
    late _LocalHitAdapter localAdapter;
    late _NullAdapter tmdb;
    var dbChanged = false;
    var localCalls = 0;
    var javdbCalls = 0;

    PanActressNameMatcher testMatcher({
      Set<String> localHits = const {'大橋未久'},
      bool javdbHits = false,
    }) {
      return PanActressNameMatcher(
        localLookup: (candidates) async {
          localCalls++;
          for (final c in candidates) {
            if (localHits.contains(c)) {
              return PanActressMatch(
                canonicalName: c,
                cover: 'https://example.invalid/cover/$c.jpg',
                avatar: 'https://example.invalid/avatar/$c.jpg',
                sourceSite: 'actress-db',
              );
            }
          }
          return null;
        },
        javdbLookup: (name, keys) async {
          javdbCalls++;
          if (javdbHits) {
            return PanActressMatch(
              canonicalName: name,
              cover: 'https://example.invalid/javdb/$name.jpg',
              avatar: '',
              sourceSite: 'javdb',
            );
          }
          return null;
        },
        avatarLookup: (name) async => '',
      );
    }

    PanScrapeService buildService({PanActressNameMatcher? matcher}) {
      return PanScrapeService(
        settings: _testSettings(),
        adapters: {'local': localAdapter, 'tmdb': tmdb},
        cache: cache,
        actressMatcher: matcher ?? testMatcher(),
        localDbChangedSince: (_) async => dbChanged,
        sleeper: (_) async {},
        nowMs: () => fixedNow,
      );
    }

    setUp(() {
      cache = PanScrapeMemoryCache(nowMs: () => fixedNow);
      tmdb = _NullAdapter();
      localAdapter = _LocalHitAdapter();
      dbChanged = false;
      localCalls = 0;
      javdbCalls = 0;
    });

    test('女优名：库换过＋本地命中→覆盖旧负回正，不问 JavDB、不走影视链', () async {
      dbChanged = true;
      const itemKey = 'pan115|folder:f0';
      await cache.put(
        itemKey,
        'actress:大橋未久',
        null,
        fileName: '大橋未久',
        reason: '演员库查不到',
      );
      final outcome = await buildService().scrape(
        panIdentify('大橋未久'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNotNull);
      expect(outcome.meta!.title, '大橋未久');
      expect(outcome.meta!.sourceSite, 'actress-db');
      expect(outcome.categoryId, 'actress');
      expect(outcome.fromCache, isFalse);
      expect(outcome.visitedSites, ['actress:actress-db']);
      expect(localCalls, 1);
      expect(javdbCalls, 0, reason: '本地命中不走在线');
      expect(tmdb.calls, 0, reason: '本地命中不走影视链');
      // 旧负已被正记录覆盖（同一条目键）。
      final record = (await cache.allRecords())[itemKey]!;
      expect(record.isNegative, isFalse);
      expect(record.identityKey, 'actress:大橋未久');
    });

    test('女优名：库没换过→旧负照认，本地一次不问', () async {
      dbChanged = false;
      const itemKey = 'pan115|folder:f0';
      await cache.put(
        itemKey,
        'actress:大橋未久',
        null,
        fileName: '大橋未久',
        reason: '演员库查不到',
      );
      final outcome = await buildService().scrape(
        panIdentify('大橋未久'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNull);
      expect(outcome.fromCache, isTrue);
      expect(localCalls, 0);
      expect(javdbCalls, 0);
    });

    test('女优名：库换过但本地仍查不到→认旧负，JavDB 不重打', () async {
      dbChanged = true;
      const itemKey = 'pan115|folder:f0';
      await cache.put(
        itemKey,
        'actress:麻美ゆま',
        null,
        fileName: '麻美ゆま',
        reason: '演员库查不到',
      );
      // JavDB 那边其实能命中——复核只重查本地，命中不了
      // 也不许回头打 JavDB（在线侧写记录时已查过）。
      final outcome = await buildService(
        matcher: testMatcher(localHits: const {}, javdbHits: true),
      ).scrape(panIdentify('麻美ゆま'), itemKey: itemKey);
      expect(outcome.meta, isNull);
      expect(outcome.fromCache, isTrue);
      expect(localCalls, 1);
      expect(javdbCalls, 0);
      expect(tmdb.calls, 0);
    });

    test('女优名：film 负＋actress 负双记录时走 actress 关口复核', () async {
      dbChanged = true;
      const itemKey = 'pan115|folder:f0';
      await cache.put(
        itemKey,
        'film:大橋未久||',
        null,
        fileName: '大橋未久',
        reason: '片名在影视库查不到：大橋未久',
      );
      await cache.put(
        'pan115|folder:other',
        'actress:大橋未久',
        null,
        fileName: '大橋未久',
        reason: '演员库查不到',
      );
      final outcome = await buildService().scrape(
        panIdentify('大橋未久'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNotNull);
      expect(outcome.meta!.sourceSite, 'actress-db');
      expect(outcome.categoryId, 'actress');
      expect(javdbCalls, 0);
    });

    test('番号：库换过＋本地命中→覆盖旧负回正，在线站一个不打', () async {
      dbChanged = true;
      const itemKey = 'pan115|file:same044';
      await cache.put(
        itemKey,
        'code:SAME-044',
        null,
        fileName: 'SAME-044',
      );
      final outcome = await buildService().scrape(
        panIdentify('SAME-044'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNotNull);
      expect(outcome.meta!.title, 'SAME-044 作品');
      expect(outcome.meta!.sourceSite, 'local');
      expect(outcome.fromCache, isFalse);
      expect(outcome.visitedSites, ['local']);
      expect(localAdapter.calls, 1);
      final record = (await cache.allRecords())[itemKey]!;
      expect(record.isNegative, isFalse);
    });

    test('番号：库没换过→旧负照认，local 适配器一次不调', () async {
      dbChanged = false;
      const itemKey = 'pan115|file:same044';
      await cache.put(
        itemKey,
        'code:SAME-044',
        null,
        fileName: 'SAME-044',
      );
      final outcome = await buildService().scrape(
        panIdentify('SAME-044'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNull);
      expect(outcome.fromCache, isTrue);
      expect(localAdapter.calls, 0);
    });

    test('番号：库换过但本地仍查不到→认旧负', () async {
      dbChanged = true;
      const itemKey = 'pan115|file:other001';
      await cache.put(
        itemKey,
        'code:OTHER-001',
        null,
        fileName: 'OTHER-001',
      );
      final outcome = await buildService().scrape(
        panIdentify('OTHER-001'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNull);
      expect(outcome.fromCache, isTrue);
      expect(localAdapter.calls, 1);
    });

    test('生产缺省探针：测试环境无平台通道→探针失败回 false，旧负照认、不抛错', () async {
      const itemKey = 'pan115|file:same044';
      await cache.put(
        itemKey,
        'code:SAME-044',
        null,
        fileName: 'SAME-044',
      );
      final service = PanScrapeService(
        settings: _testSettings(),
        adapters: {'local': localAdapter},
        cache: cache,
        sleeper: (_) async {},
        nowMs: () => fixedNow,
      );
      final outcome = await service.scrape(
        panIdentify('SAME-044'),
        itemKey: itemKey,
      );
      expect(outcome.meta, isNull);
      expect(outcome.fromCache, isTrue);
      expect(localAdapter.calls, 0);
    });
  });
}
