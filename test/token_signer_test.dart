import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/local_media_proxy.dart';
import 'package:fqapp/services/token_signer.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 短签名 token 自动续签（2026-12-07，用户实报鉴黄师「等待首帧 403 / 2004」）。
///
/// 真网实测过的事实（javrate / avking 这套 CDN）：
/// - 分片不带 `?token=…&expires=…&token_path=…` → 403（552B 错误页）；
/// - 带上 → 200，`video/mp2t` 真视频数据；
/// - `expires` 只有 30 秒，45 秒后同一个地址 → 又 403；
/// - 官方播放器内部每 ≤20 秒打一次 `/api/token/generate` 换新 token；
/// - 我们自己打这个接口实测 ~100ms，回的 token 能取任意分片、不需要 vid。
///
/// 这里验三件事：地址尾巴上的续签材料能解出来、换签请求签得对、本地
/// 代理在 token 过期/被拒时会换一枚再取，不把 403 丢给播放器。
void main() {
  group('续签材料解析', () {
    test('地址尾巴上的 fqtoken 能解出来，地址本体不变', () {
      final url =
          'https://cdn.test/a/playlist.m3u8?token=old&expires=1&token_path=%2Fa%2F'
          '#fqtoken=https://site.test/api/token/generate|sid-1|mid-2|gid-3|aB+c/9=|1796577426|https://site.test/player/v2?payload=x';
      final parsed = TokenSigner.parse(url);
      expect(parsed, isNotNull);
      expect(
        parsed!.url,
        'https://cdn.test/a/playlist.m3u8?token=old&expires=1&token_path=%2Fa%2F',
      );
      expect(parsed.signer.api, 'https://site.test/api/token/generate');
      expect(parsed.signer.sessionId, 'sid-1');
      expect(parsed.signer.movieId, 'mid-2');
      expect(parsed.signer.guidId, 'gid-3');
      expect(parsed.signer.secret, 'aB+c/9=');
      expect(parsed.signer.issuedAt, 1796577426);
    });

    test('没有材料 / 参数不全：回 null，地址原样走老路', () {
      expect(TokenSigner.parse('https://cdn.test/a.m3u8'), isNull);
      expect(
        TokenSigner.parse('https://cdn.test/a.m3u8#fqtoken=only|three|parts'),
        isNull,
      );
      expect(TokenSigner.hasDescriptor('https://x/a.m3u8#fqtoken=1|2'), isTrue);
      expect(TokenSigner.hasDescriptor('https://x/a.m3u8'), isFalse);
    });

    test('换签只替换 token 三件，路径与 vid 等其它参数保留', () {
      final out = TokenSigner.applyQuery(
        'https://cdn.test/d/720p/video0.ts?token=old&expires=1&token_path=%2Fd%2F&vid=abc',
        'token=new&expires=99&token_path=%2Fd%2F',
      );
      expect(
        out,
        'https://cdn.test/d/720p/video0.ts?vid=abc&token=new&expires=99&token_path=%2Fd%2F',
      );
      expect(
        TokenSigner.applyQuery(
          'https://cdn.test/d/video0.ts',
          'token=new&expires=99&token_path=%2Fd%2F',
        ),
        'https://cdn.test/d/video0.ts?token=new&expires=99&token_path=%2Fd%2F',
      );
    });
  });

  group('续签请求签名', () {
    test('HMAC 用 UTF-8 密钥签 movieId|timestamp|sessionId，回包解出新 token', () async {
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var received = <String, dynamic>{};
      api.listen((request) async {
        received = jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>;
        final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'success': true,
          'data': {
            'token': 'HS256-new',
            'expires': expires,
            'tokenPath': '%2Fdir%2F',
          },
        }));
        await request.response.close();
      });

      final signer = TokenSigner(
        api: 'http://127.0.0.1:${api.port}/token',
        sessionId: 'sid',
        movieId: 'mid',
        guidId: 'gid',
        secret: 'c2VjcmV0',
        issuedAt: 1796577426,
        pageUrl: 'https://site.test/player/v2',
      );
      final query = await signer.tokenQuery();
      expect(query, startsWith('token=HS256-new&expires='));
      expect(query, contains('token_path=%2Fdir%2F'));
      expect(received['sessionId'], 'sid');
      expect(received['movieId'], 'mid');
      expect(received['guidId'], 'gid');
      expect(received['signature'], isNotEmpty);
      expect(signer.secondsLeft, greaterThan(20));
      await api.close(force: true);
    });

    test('签名接口挂掉：回 null，不抛错（调用方保持原地址）', () async {
      final signer = TokenSigner(
        api: 'http://127.0.0.1:1/token',
        sessionId: 's',
        movieId: 'm',
        guidId: 'g',
        secret: 'k',
        issuedAt: 1,
        pageUrl: 'https://site.test/p',
      );
      expect(await signer.tokenQuery(), isNull);
    });
  });

  group('本地代理：token 过期自己换一枚再取', () {
    late HttpServer cdn;
    late HttpServer api;
    var cdnHits = 0;
    var refreshCount = 0;
    final playlist =
        '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\n720p/video0.ts\n#EXTINF:4.0,\n720p/video1.ts\n';

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // 测试 binding 会把所有 HttpClient 变成 400 桩；本地代理要真连
      // 本机的假 CDN，所以把桩撤掉，回到真实 HttpClient。
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      LocalMediaProxy.instance.debugResetForTest();
      await LocalMediaProxy.instance.ensureStarted();
      cdnHits = 0;
      refreshCount = 0;

      // 假签名接口：第一次给 stale-token，第二次起给 good-token。
      api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api.listen((request) async {
        refreshCount++;
        final token = refreshCount == 1 ? 'stale-token' : 'good-token';
        final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'success': true,
          'data': {
            'token': token,
            'expires': expires,
            'tokenPath': '%2Fmedia%2F',
          },
        }));
        await request.response.close();
      });

      // 假 CDN：token 不是 good-token 一律 403（真网 552B 错误页同款）。
      cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdn.listen((request) async {
        cdnHits++;
        final token = request.uri.queryParameters['token'];
        if (token != 'good-token') {
          request.response.statusCode = 403;
          request.response.headers.contentType = ContentType.html;
          request.response.write('<html><body>forbidden</body></html>');
          await request.response.close();
          return;
        }
        if (request.uri.path.endsWith('.m3u8')) {
          request.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          request.response.write(playlist);
        } else {
          request.response.headers.contentType =
              ContentType('video', 'mp2t');
          request.response.add(List<int>.generate(64, (i) => i));
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await cdn.close(force: true);
      await api.close(force: true);
      await LocalMediaProxy.instance.stop();
    });

    Future<({int status, String body})> fetchProxied(String url) async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        return (status: response.statusCode, body: body);
      } finally {
        client.close(force: true);
      }
    }

    String descriptor() {
      final apiUrl = 'http://127.0.0.1:${api.port}/api/token/generate';
      return '#fqtoken=$apiUrl|sid|mid|gid|c2VjcmV0|1796577426|https://site.test/player/v2';
    }

    test('首请求就换上新鲜 token：播放列表 200 且分片行带新 token', () async {
      final target =
          'http://127.0.0.1:${cdn.port}/media/playlist.m3u8?token=old&expires=1&token_path=%2Fmedia%2F';
      final proxied = await LocalMediaProxy.instance.register(
        targetUrl: target + descriptor(),
        headers: const {},
      );
      expect(proxied, isNot(target), reason: '挂续签材料的地址必须进本地代理');
      expect(proxied.contains('fqtoken='), isFalse, reason: '标记不能漏给播放器');
      final first = await fetchProxied(proxied);
      // 第一次签名给 stale-token → 403 → 强制换签 → good-token → 200
      expect(first.status, 200);
      expect(first.body, contains('/r/'));
      // 分片地址编在 /r/ 后面（base64），看不出 token；直接取一次见真章：
      // 假 CDN 只认 good-token，取得到分片字节才说明换签生效。
      final segLine = first.body
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.startsWith('http://127.0.0.1:'));
      final seg = await fetchProxied(segLine);
      expect(seg.status, 200);
      expect(seg.body.length, greaterThan(0));
      expect(refreshCount, greaterThanOrEqualTo(2));
      expect(cdnHits, greaterThanOrEqualTo(2));
    });
  });
}
