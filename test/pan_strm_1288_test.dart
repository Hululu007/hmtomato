// 12.88 第十一件：网盘 .strm 多媒体播放。
// .strm 当视频条目进墙/刮削，点开读一行网址播（302 由播放器跟随），
// 支持 Kodi 式请求头后缀与 #EXTM3U 注释行。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/cloud_credential_store.dart';
import 'package:fqapp/cloud_drive/cloud_drive_engine.dart';
import 'package:fqapp/cloud_drive/cloud_drive_models.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/cloud_providers.dart';
import 'package:fqapp/cloud_drive/pan_media_wall.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';

class _StrmProvider extends CloudDriveProvider {
  final Map<String, List<CloudDriveFile>> folders = {};

  @override
  String get id => 'stub';
  @override
  String get displayName => '桩网盘';
  @override
  String get appName => 'stub';
  @override
  String get rootFolderId => '0';
  @override
  void Function(String, CloudCredentials)? onCredentialsRefreshed;
  @override
  void Function(String, String)? onSessionExpired;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) =>
      throw UnimplementedError();
  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) => throw UnimplementedError();

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async => CloudFolderPage(
    files: folders[folderId] ?? const [],
    hasMore: false,
  );

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) => throw UnsupportedError('桩无搜索');

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async => CloudDirectLink(
    url: 'https://pan.example/${file.id}.strm',
    headers: const {'Cookie': 'pan=secret'},
  );

  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) => throw UnimplementedError();
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) => throw UnimplementedError();
}

void main() {
  group('.strm 分类与广告过滤', () {
    test('扩展名判视频，provider 提示也不能改判', () {
      expect(kindFromExtension('ABC-123.strm'), CloudFileKind.video);
      expect(
        classifyCloudFile(
          name: 'ABC-123.strm',
          isFolder: false,
          providerHint: CloudFileKind.other,
        ),
        CloudFileKind.video,
      );
      expect(
        classifyCloudFile(
          name: 'ABC-123.STRM',
          isFolder: false,
          providerHint: CloudFileKind.audio,
        ),
        CloudFileKind.video,
      );
    });

    test('可列出、不进广告扩展名、小文件不判疑似广告', () {
      const file = CloudDriveFile(
        id: 's1',
        name: 'ABC-123.strm',
        isFolder: false,
        kind: CloudFileKind.video,
        sizeBytes: 120,
      );
      expect(isListableDriveFile(file), isTrue);
      expect(panAutoAdExtensions.contains('strm'), isFalse);
      expect(isSuspectedAdVideo(file), isFalse);
    });

    test('刮削识别与 mp4 同口径提番号', () {
      final identity = panIdentify('ABC-123.strm');
      expect(identity.code, 'ABC-123');
      expect(identity.kind, PanScrapeKind.coded);
    });

    test('刮削成果进墙正记录（带封面）', () {
      final data = buildPanMediaWall(
        records: {
          'stub|s1': const PanScrapeCacheRecord(
            atMs: 1000,
            identityKey: 'code:ABC-123',
            fileName: 'ABC-123.strm',
            sizeBytes: 120,
            meta: PanScrapedMeta(
              title: '某作品',
              code: 'ABC-123',
              poster: 'https://img.example/p.jpg',
            ),
          ),
        },
        providerScope: {'stub'},
      );
      expect(data.ads, isEmpty);
      expect(data.unidentified, isEmpty);
      expect(data.recent.single.fileName, 'ABC-123.strm');
      expect(data.recent.single.cover, 'https://img.example/p.jpg');
    });
  });

  group('parseStrmTarget', () {
    test('纯网址一行', () {
      final target = parseStrmTarget('https://nas.example/movie.mkv\n');
      expect(target?.url, 'https://nas.example/movie.mkv');
      expect(target?.headers, isEmpty);
    });

    test('跳过 BOM/空行/#EXTM3U 注释行', () {
      final target = parseStrmTarget(
        '\uFEFF#EXTM3U\n#EXTINF:-1,标题\n\nhttps://nas.example/a.m3u8\n',
      );
      expect(target?.url, 'https://nas.example/a.m3u8');
    });

    test('Kodi 式请求头后缀', () {
      final target = parseStrmTarget(
        'https://nas.example/a.mkv|User-Agent=Mozilla%2F5.0&Referer=https://nas.example/',
      );
      expect(target?.url, 'https://nas.example/a.mkv');
      expect(target?.headers['User-Agent'], 'Mozilla/5.0');
      expect(target?.headers['Referer'], 'https://nas.example/');
    });

    test('相对地址/磁力/空文件回 null', () {
      expect(parseStrmTarget('/local/movie.mkv'), isNull);
      expect(parseStrmTarget('magnet:?xt=urn:btih:abc'), isNull);
      expect(parseStrmTarget('  \n#只有注释\n'), isNull);
    });
  });

  group('引擎 resolve .strm', () {
    test('读内容网址播，网盘 Cookie 不外泄，strm 自带头透传', () async {
      final dir = await Directory.systemTemp.createTemp('strm_1288_');
      addTearDown(() => dir.delete(recursive: true));
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CloudCredentialStore(prefs);
      await store.save(
        'stub',
        const CloudCredentials(fields: {'cookie': 'a=b'}, savedAtMs: 1),
      );
      final provider = _StrmProvider()
        ..folders['0'] = const [
          CloudDriveFile(
            id: 's1',
            name: 'ABC-123.strm',
            isFolder: false,
            kind: CloudFileKind.video,
            sizeBytes: 120,
          ),
        ];
      var fetchedWithCookie = false;
      final engine = CloudDriveEngine(
        credentialStore: store,
        httpClient: http_testing.MockClient((request) async {
          fetchedWithCookie = request.headers['Cookie'] == 'pan=secret';
          return http.Response(
            'https://nas.example/redirect.mkv|User-Agent=StrmUA',
            200,
          );
        }),
        showSuspectedAds: () => false,
        providers: {'stub': provider},
        catalogCacheDir: () async => dir,
      );
      final page = await engine.catalog(
        source: 'cloud:stub',
        page: 1,
        query: '',
        category: '',
      );
      expect(page.items.map((d) => d.id), contains('stub:s1'));
      const drama = Drama(
        id: 'stub:s1',
        source: 'cloud:stub',
        title: 'ABC-123.strm',
      );
      final detail = await engine.detail(drama);
      expect(detail.episodes, hasLength(1));
      final plan = await engine.resolve(
        drama,
        Episode(const {'id': 's1', 'title': 'ABC-123.strm'}, 1),
      );
      expect(fetchedWithCookie, isTrue);
      expect(plan.url, 'https://nas.example/redirect.mkv');
      expect(plan.headers['User-Agent'], 'StrmUA');
      expect(plan.headers.containsKey('Cookie'), isFalse);
    });
  });
}
