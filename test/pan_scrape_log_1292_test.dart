// 12.92 刮削识别率修复（真机日志样本）：日期番号厂商识别、
// 系统夹名不当女优、文件名兜底归类、B 层登记站跳过、日志去重。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapters_impl.dart';
import 'package:fqapp/cloud_drive/pan_scrape_archive.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_log.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';

class _NullAdapter extends PanScrapeAdapter {
  _NullAdapter(this._id);
  final String _id;
  int calls = 0;
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs[_id]!;
  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    calls++;
    return null;
  }
}

void main() {
  group('日期番号厂商识别（日志真实样本）', () {
    test('加勒比/一本道/Paco 后缀与前缀都认无码+厂商', () {
      final carib = panIdentify('092926-001-CARIB');
      expect(carib.kind, PanScrapeKind.uncensored);
      expect(carib.code, '092926-001');
      expect(carib.studio, 'carib');
      expect(carib.stableKey, 'code:092926-001@carib');

      final pon = panIdentify('092226_001-1PON');
      expect(pon.kind, PanScrapeKind.uncensored);
      expect(pon.studio, '1pon');

      final paco = panIdentify('092926_100-PACO');
      expect(paco.studio, 'paco');

      expect(panIdentify('1pondo-050115_071-FHD').studio, '1pon');
      expect(
        panIdentify('madoubt.com pacopacomama-091026_100').studio,
        'paco',
      );
      expect(panIdentify('Carib-072915-932').studio, 'carib');
    });

    test('同号不同厂商钥匙不同，不串片', () {
      expect(
        panIdentify('092226_001-1PON').stableKey,
        isNot(panIdentify('092226-001-CARIB').stableKey),
      );
    });

    test('查询变体带厂商全名，裸日期 number 不认', () {
      final id = panIdentify('092926-001-CARIB');
      expect(panCodeQueryVariants(id).first, 'CARIBBEANCOM-092926-001');
      expect(panNumberMatches(id, 'CARIBBEANCOM-092926-001'), isTrue);
      expect(panNumberMatches(id, '092926-001'), isFalse);
      final pon = panIdentify('092226_001-1PON');
      expect(panCodeQueryVariants(pon).first, '1PONDO-092226_001');
      expect(panNumberMatches(pon, '1PONDO-092226_001'), isTrue);
      final paco = panIdentify('092926_100-PACO');
      expect(panCodeQueryVariants(paco).first, 'PACOPACOMAMA-092926_100');
    });

    test('系统夹名不是女优名', () {
      expect(panIdentify('云下载').kind, isNot(PanScrapeKind.actress));
      expect(panIdentify('全部').kind, isNot(PanScrapeKind.actress));
      expect(panIdentify('最近接收').kind, isNot(PanScrapeKind.actress));
      expect(panIsSystemFolderName('影音娱乐'), isTrue);
    });
  });

  group('文件名兜底归类', () {
    test('合辑/福利姬归国产，欧美厂牌与人名归欧美', () {
      expect(
        panFallbackCategory(rawName: '洛麗塔福利姬｜喵喵醬｜合輯 01.mp4'),
        'domestic_adult',
      );
      expect(
        panFallbackCategory(rawName: '[中文字幕]Blacked.17.02.19.Alexa.Grace'),
        'western',
      );
      expect(panFallbackCategory(rawName: 'Parker Ambrose'), 'western');
      expect(panFallbackCategory(rawName: '宣傳文檔'), isNull);
      expect(panFallbackCategory(rawName: 'BTRGFJF (6)'), isNull);
    });
  });

  group('服务层兜底与跳站', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('pan1292-');
    });
    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    PanScrapeService service(Map<String, PanScrapeAdapter> adapters) =>
        PanScrapeService(
          settings: PanScrapeDefaults.settings,
          adapters: adapters,
          cache: PanScrapeMemoryCache(),
          scrapeLog: PanScrapeLog(directoryProvider: () async => dir),
          sleeper: (_) async {},
        );

    test('日期番号链落空 partial 进墙无码，云下载不当女优', () async {
      final adapters = {
        'local': _NullAdapter('local'),
        'javdb': _NullAdapter('javdb'),
        'avsox': _NullAdapter('avsox'),
      };
      final outcome = await service(adapters).scrape(
        panIdentify('092926-001-CARIB'),
        itemKey: 'pan115|pan115:f1',
        parentActressName: '云下载',
        parentFolderName: '云下载',
      );
      expect(outcome.meta, isNotNull);
      expect(outcome.categoryId, 'uncensored');
      expect(outcome.meta!.maker, '加勒比');
      expect(outcome.meta!.actresses, isNot(contains('云下载')));
      expect(outcome.complete, isFalse);
    });

    test('B 层登记站不走链不记 visited', () async {
      final settings = PanScrapeDefaults.settings.copyWith(
        enabledSites: {...PanScrapeDefaults.settings.enabledSites, 'jable'},
      );
      final svc = PanScrapeService(
        settings: settings,
        adapters: {
          'local': _NullAdapter('local'),
          'javdb': _NullAdapter('javdb'),
          'jable': PanSpecOnlyAdapter(panScrapeSiteSpecs['jable']!),
        },
        cache: PanScrapeMemoryCache(),
        scrapeLog: PanScrapeLog(directoryProvider: () async => dir),
        sleeper: (_) async {},
      );
      final outcome = await svc.scrape(
        panIdentify('ROE-526.mp4'),
        itemKey: 'pan115|pan115:f2',
      );
      expect(outcome.visitedSites, isNot(contains('jable')));
      // coded 查不到也 partial 进墙有码，不挂未识别。
      expect(outcome.categoryId, 'coded');
      expect(outcome.meta!.title, 'ROE-526');
    });

    test('无番号合辑视频兜底国产进墙', () async {
      final adapters = {
        'tmdb': _NullAdapter('tmdb'),
        'douban': _NullAdapter('douban'),
        'bangumi': _NullAdapter('bangumi'),
      };
      final outcome = await service(adapters).scrape(
        panIdentify('洛麗塔福利姬｜喵喵醬｜合輯 公園露出 01.mp4'),
        itemKey: 'pan115|pan115:f3',
      );
      expect(outcome.categoryId, 'domestic_adult');
      expect(outcome.meta, isNotNull);
    });
  });

  group('日志去重与乱码清洗', () {
    test('同条目同结果只记一次，替换字符不进日志', () async {
      final dir = await Directory.systemTemp.createTemp('pan1292log-');
      addTearDown(() => dir.delete(recursive: true));
      final log = PanScrapeLog(directoryProvider: () async => dir);
      for (var i = 0; i < 3; i++) {
        await log.record(
          providerId: 'pan115',
          itemKey: 'pan115|pan115:f1',
          rawName: '某片.mp4',
          result: 'unidentified',
          reason: '查不到\uFFFD',
        );
      }
      final text = await log.readText();
      expect(text.split('\n').where((e) => e.isNotEmpty).length, 1);
      expect(text, isNot(contains('\uFFFD')));
    });
  });

  group('墙：非视频负记录进其他组', () {
    test('图片负记录不挂未识别', () {
      final wall = buildPanMediaWall(
        records: {
          'pan115|pan115:img1': const PanScrapeCacheRecord(
            identityKey: 'film:cover||',
            meta: null,
            atMs: 1,
            fileName: 'cover.jpg',
          ),
        },
        providerScope: {'pan115'},
      );
      expect(wall.unidentified, isEmpty);
      expect(wall.groups.single.id, panMediaWallOtherGroupId);
    });
  });
}
