import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/local_media_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放列表 token 查询串继承（2026-12-07，用户实报鉴黄师「等待首帧 403」）。
///
/// 真网实测（cloud-hot-2.avking.xyz）：
///   master  `/…/playlist.m3u8?token=…&expires=…&token_path=…` → 200
///   分片    `/…/720p/video0.ts`（不带查询串）               → 403，552 字节
///   分片    `/…/720p/video0.ts?token=…&expires=…&token_path=…` → 200，229736 字节
/// 也就是说 CDN 要求分片也带父级那份 token，而 m3u8 里子行是相对路径、
/// 自己不带查询串，按 RFC 3986 解析查询串就丢了。
///
/// 这里起一个同款假 CDN（缺任一 token 参数一律 403），走本地代理整链：
/// master → 变体 → 分片，验证继承生效、且下载到的就是真分片字节。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  const token = 'HS256-testtoken';
  const query = 'token=$token&expires=1796576771&token_path=%2F35063eb2%2F';

  late HttpServer upstream;
  late List<int> segmentBytes;
  var segmentHits = 0;
  var segmentBlocked = 0;

  bool authorized(HttpRequest request) {
    final q = request.uri.queryParameters;
    return q['token'] == token &&
        q['expires'] != null &&
        q['token_path'] != null;
  }

  setUp(() async {
    // TestWidgetsFlutterBinding 默认装了一层 HttpOverrides，把所有
    // HttpClient 请求变成 400 空包；这里要真跑本机假 CDN，置空它。
    HttpOverrides.global = null;
    LocalMediaProxy.instance.debugResetForTest();
    await LocalMediaProxy.instance.ensureStarted();
    segmentHits = 0;
    segmentBlocked = 0;
    segmentBytes = List<int>.generate(1024, (i) => (i * 13) % 251);
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path.endsWith('/playlist.m3u8')) {
        if (!authorized(request)) {
          response.statusCode = 403;
          response.headers.contentType = ContentType.html;
          response.write('403 Forbidden');
          await response.close();
          return;
        }
        response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        final variant = path.contains('/own/') ? 'sub/video.m3u8' : '720p/video.m3u8';
        response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1981794\n$variant\n');
        await response.close();
        return;
      }
      if (path.endsWith('/sub/video.m3u8')) {
        if (!authorized(request)) {
          response.statusCode = 403;
          response.headers.contentType = ContentType.html;
          response.write('403 Forbidden');
          await response.close();
          return;
        }
        response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        // 子行自带一套 token：必须原样保留，不能被父级覆盖。
        response.write(
          '#EXTM3U\n#EXT-X-TARGETDURATION:4\n'
          '#EXTINF:4.0,\nvideo9.ts?token=owntoken&expires=1&token_path=%2Fown%2F\n'
          '#EXT-X-ENDLIST\n',
        );
        await response.close();
        return;
      }
      if (path.endsWith('/720p/video.m3u8')) {
        if (!authorized(request)) {
          response.statusCode = 403;
          response.headers.contentType = ContentType.html;
          response.write('403 Forbidden');
          await response.close();
          return;
        }
        response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        response.write(
          '#EXTM3U\n#EXT-X-TARGETDURATION:4\n'
          '#EXTINF:4.0,\nvideo0.ts\n'
          '#EXTINF:4.0,\nvideo1.ts\n#EXT-X-ENDLIST\n',
        );
        await response.close();
        return;
      }
      // 分片：必须带完整 token，否则 403（真网同款）。
      if (path.endsWith('video9.ts')) {
        if (request.uri.queryParameters['token'] != 'owntoken') {
          segmentBlocked++;
          response.statusCode = 403;
          response.headers.contentType = ContentType.html;
          response.write('403 Forbidden');
          await response.close();
          return;
        }
        segmentHits++;
        response.headers.contentType = ContentType('video', 'mp2t');
        response.add(segmentBytes);
        await response.close();
        return;
      }
      if (!authorized(request)) {
        segmentBlocked++;
        response.statusCode = 403;
        response.headers.contentType = ContentType.html;
        response.write('403 Forbidden');
        await response.close();
        return;
      }
      segmentHits++;
      response.headers.contentType = ContentType('video', 'mp2t');
      response.add(segmentBytes);
      await response.close();
    });
  });

  tearDown(() async {
    await upstream.close(force: true);
    await LocalMediaProxy.instance.stop();
  });

  Future<String> getText(String url) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(url))).close();
      final text = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 200, reason: 'url=$url body=$text');
      return text;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<int>> getBytes(String url) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(url))).close();
      expect(response.statusCode, 200);
      return await response.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
    } finally {
      client.close(force: true);
    }
  }

  String firstUriLine(String playlist) {
    for (final line in playlist.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      return trimmed;
    }
    fail('播放列表里没有子地址行');
  }

  test('master → 变体 → 分片：token 查询串逐级继承，分片 200', () async {
    final master =
        'http://127.0.0.1:${upstream.port}/35063eb2/playlist.m3u8?$query';
    final proxiedMaster = await LocalMediaProxy.instance.register(
      targetUrl: master,
      headers: {'Referer': 'https://www.javrate.com/'},
    );

    final masterText = await getText(proxiedMaster);
    final variantProxied = firstUriLine(masterText);

    final subText = await getText(variantProxied);
    final segmentProxied = firstUriLine(subText);
    final bytes = await getBytes(segmentProxied);

    expect(bytes, segmentBytes, reason: '拿到的是真分片字节，不是 403 页');
    expect(segmentHits, greaterThan(0));
    expect(segmentBlocked, 0, reason: '分片一次都不该被 CDN 403');
  });

  test('子地址自带的查询串不被父级覆盖', () async {
    final master =
        'http://127.0.0.1:${upstream.port}/own/playlist.m3u8?$query';
    final proxiedMaster = await LocalMediaProxy.instance.register(
      targetUrl: master,
      headers: {'Referer': 'https://www.javrate.com/'},
    );
    final masterText = await getText(proxiedMaster);
    final subText = await getText(firstUriLine(masterText));
    final segmentProxied = firstUriLine(subText);
    final bytes = await getBytes(segmentProxied);
    expect(bytes, segmentBytes);
    // 自己带 token 的行要原样保留（上游只会认 owntoken 这一份）；
    // 代理地址是 base64 包的，解回原始地址再看。
    final encoded = Uri.parse(segmentProxied).pathSegments.last;
    final clean = encoded.split('.').first;
    final padded = clean + ('=' * ((4 - clean.length % 4) % 4));
    final decoded = utf8.decode(base64Url.decode(padded));
    expect(decoded, contains('token=owntoken'));
    expect(decoded, isNot(contains('HS256-testtoken')));
  });
}
