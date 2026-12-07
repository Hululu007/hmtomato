// 带头回值承接修复批（2026-12-07）复现＋回归：
// MissAV v2 规则在官方海阔 App 能播、鸿蒙视界不能播——同规则同
// 回值（地址 + `;{Referer@详情页}` 头段），病在我方消费层承接。
// 本文件逐环钉：lazy 回值归一 → 客户端 playSource → 播放漏斗
// mapSitePlaySource → 本地代理 → 播放器裸拉三环（清单/变体/分片），
// 桩 CDN 全环查 Referer，缺头即 403。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_site_play.dart';
import 'package:fqapp/services/local_media_proxy.dart';

Map<String, dynamic> _envelope(Map<String, dynamic> extra) => {
  '__hkEnvelope': 1,
  'vars': <String, dynamic>{},
  ...extra,
};

class _Eval {
  _Eval(this.handler);
  final List<String> scripts = [];
  final Future<dynamic> Function(String script) handler;
  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    return handler(script);
  }
}

HaikuoSiteContentClient _client(_Eval eval, {required String id}) {
  final program = HaikuoProgram(
    id: id,
    name: '带头回值测试规则',
    rawJson: jsonEncode({
      'title': '带头回值测试规则',
      'url': 'https://missav.live',
      'find_rule': 'js:setResult([])',
    }),
    url: 'https://missav.live',
  );
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: eval.call,
    varsStore: HaikuoVarsStore(),
  );
}

/// 与 prelude `__hkRegisterLazy` 同构的选集地址：base@lazyRule=.js:(fn)(base)。
String _lazyPayload(String base, String fnSource) =>
    '$base@lazyRule=.js:($fnSource)(${jsonEncode(base)})';

const _page = 'https://missav.live/cn/idpc-007';
const _fn =
    'function playFn(input) { return "https://cdn.example.com/v.m3u8"; }';

void main() {
  group('客户端链：lazy 回带头串', () {
    test('MissAV 形态：lazy 回 地址;{Referer@详情页} → 源带头、地址摘净', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy': 'https://c.surrit.com/uuid-1/playlist.m3u8;{Referer@$_page}',
      }));
      final client = _client(eval, id: 'hdr-missav');
      final source = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://c.surrit.com/uuid-1/playlist.m3u8');
      expect(source.headers['Referer'], _page);
    });

    test('多头 && 拼接：Cookie/Referer/User-Agent 三头齐', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy':
            'https://cdn.example.com/v.m3u8;{Cookie@a=1&&Referer@https://r.example.com/&&User-Agent@UA-X}',
      }));
      final client = _client(eval, id: 'hdr-multi');
      final source = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/v.m3u8');
      expect(source.headers['Cookie'], 'a=1');
      expect(source.headers['Referer'], 'https://r.example.com/');
      expect(source.headers['User-Agent'], 'UA-X');
    });

    test('头段与旗标共存（旗标在头段后）：#isVideo=true# 不吞头', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy': 'https://cdn.example.com/v.m3u8;{Referer@$_page}#isVideo=true#',
      }));
      final client = _client(eval, id: 'hdr-flag-after');
      final source = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/v.m3u8');
      expect(source.headers['Referer'], _page);
    });

    test('头段与旗标共存（旗标在头段前）：#isVideo=true# 不吞头', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy': 'https://cdn.example.com/v.m3u8#isVideo=true#;{Referer@$_page}',
      }));
      final client = _client(eval, id: 'hdr-flag-before');
      final source = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/v.m3u8');
      expect(source.headers['Referer'], _page);
    });
  });

  group('客户端链：JSON/对象形态的内嵌头段', () {
    test('播放 JSON 字符串：urls 条目带头段 → 地址摘净、头并入（结构化头优先）', () async {
      final eval = _Eval((_) async => _envelope(const {}));
      final client = _client(eval, id: 'hdr-json');
      final payload = jsonEncode({
        'urls': [
          'https://cdn.example.com/a.m3u8;{Referer@https://suffix.example.com/&&Cookie@sess=9}',
          'https://cdn.example.com/b.m3u8;{Referer@https://rb.example.com/}',
        ],
        'names': ['主线', '备线'],
        'headers': {'Referer': 'https://json.example.com/'},
      });
      final source = await client.playSource(
        DramaSiteEpisode(videoId: payload, title: '正片', seriesId: 's'),
      );
      expect(source.url, 'https://cdn.example.com/a.m3u8');
      // 结构化 headers 优先于内嵌头段；头段独有的 Cookie 存活。
      expect(source.headers['Referer'], 'https://json.example.com/');
      expect(source.headers['Cookie'], 'sess=9');
      // 变体地址摘净（后缀不再原样进播放器）。
      expect(source.variants.single.url, 'https://cdn.example.com/b.m3u8');
    });

    test('lazy 媒体对象：url 字段带头段 → 地址摘净、头并入', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy': {
          'url': 'https://cdn.example.com/o.m3u8;{Referer@$_page}',
          'header': {'User-Agent': 'UA-OBJ'},
        },
      }));
      final client = _client(eval, id: 'hdr-object');
      final source = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(source.url, 'https://cdn.example.com/o.m3u8');
      expect(source.headers['Referer'], _page);
      expect(source.headers['User-Agent'], 'UA-OBJ');
    });
  });

  group('图片侧后缀解析', () {
    test('@Referer= 后缀：净址摘净、头成表（不再整段丢弃）', () {
      final item = {
        'pic': 'https://img.example.com/c.jpg@Referer=https://missav.live/',
      };
      expect(haikuoItemPic(item), 'https://img.example.com/c.jpg');
      expect(
        haikuoItemPicHeaders(item)['Referer'],
        'https://missav.live/',
      );
    });

    test('@headers={...} 后缀：JSON 头成表', () {
      final item = {
        'pic':
            'https://img.example.com/c.jpg@headers={"Referer":"https://r.example.com/","User-Agent":"UA-P"}',
      };
      expect(haikuoItemPic(item), 'https://img.example.com/c.jpg');
      final headers = haikuoItemPicHeaders(item);
      expect(headers['Referer'], 'https://r.example.com/');
      expect(headers['User-Agent'], 'UA-P');
    });
  });

  group('代理链：桩 CDN 全环查 Referer', () {
    late HttpServer cdn;
    late String cdnBase;
    final seenReferers = <String, String?>{};

    setUp(() async {
      // 代理服务清单路径要读去广告偏好（SharedPreferences），
      // 测试环境先给空表，否则插件缺失会让代理回 502（台上实证
      // 的假断点，与真机无关）。
      SharedPreferences.setMockInitialValues({});
      seenReferers.clear();
      cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cdnBase = 'http://${cdn.address.host}:${cdn.port}';
      cdn.listen((req) {
        final path = req.uri.path;
        seenReferers[path] = req.headers.value('referer');
        final ok = req.headers.value('referer') == _page;
        if (!ok) {
          req.response.statusCode = 403;
          req.response.close();
          return;
        }
        if (req.method == 'HEAD') {
          req.response.headers.set(
            'content-type',
            'application/vnd.apple.mpegurl',
          );
          req.response.close();
          return;
        }
        if (path == '/master.m3u8') {
          req.response.headers.set(
            'content-type',
            'application/vnd.apple.mpegurl',
          );
          req.response.write(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=800000\n'
            'variant.m3u8\n',
          );
        } else if (path == '/variant.m3u8') {
          req.response.headers.set(
            'content-type',
            'application/vnd.apple.mpegurl',
          );
          req.response.write(
            '#EXTM3U\n'
            '#EXT-X-TARGETDURATION:10\n'
            '#EXTINF:10,\n'
            'seg1.ts\n'
            '#EXT-X-ENDLIST\n',
          );
        } else if (path == '/seg1.ts') {
          req.response.headers.set('content-type', 'video/MP2T');
          req.response.write('SEGDATA');
        } else {
          req.response.statusCode = 404;
        }
        req.response.close();
      });
    });

    tearDown(() async {
      await cdn.close(force: true);
      LocalMediaProxy.instance.debugResetForTest();
    });

    // 注意：必须用普通 test 而非 testWidgets——后者的绑定会把
    // HttpClient 全局换成恒回 400 的桩，真网络断言无从谈起。
    test('播放器裸拉三环全通、桩 CDN 三环都收到 Referer', () async {
      final eval = _Eval((_) async => _envelope({
        'lazy': '$cdnBase/master.m3u8;{Referer@$_page}',
      }));
      final client = _client(eval, id: 'hdr-proxy');
      final raw = await client.playSource(
        DramaSiteEpisode(
          videoId: _lazyPayload(_page, _fn),
          title: '正片',
          seriesId: 's',
        ),
      );
      expect(raw.url, '$cdnBase/master.m3u8');
      expect(raw.headers['Referer'], _page);

      final mapped = await mapSitePlaySource(client, raw);
      expect(mapped.url, isNot(raw.url), reason: '带头源必须过本地代理');

      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<String> getText(String url) async {
        final r = await http.getUrl(Uri.parse(url));
        final resp = await r.close();
        final body = await resp.transform(utf8.decoder).join();
        expect(resp.statusCode, 200, reason: 'GET $url');
        return body;
      }

      final master = await getText(mapped.url);
      expect(master, contains('#EXTM3U'));
      final variantLine = master
          .split('\n')
          .firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#'));
      final variant = await getText(variantLine.trim());
      final segLine = variant
          .split('\n')
          .firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#'));
      final seg = await getText(segLine.trim());
      expect(seg, 'SEGDATA');
      expect(seenReferers['/master.m3u8'], _page);
      expect(seenReferers['/variant.m3u8'], _page);
      expect(seenReferers['/seg1.ts'], _page);
    });
  });
}
