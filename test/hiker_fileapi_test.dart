// 注意（P-10 行 10 R2，2026-12-07）：本文件 P-CORE 移植时去掉的
// 3 个行 10 R2（媒体对象形归一）用例已随 R2 落入恢复——两则 lazy
// 媒体对象形＋haikuoParsePlayJson 媒体对象形分工（见「lazy 归一」组）。
// 文件批（2026-12-06）新增断言：原生路 saveFile 家族的 Dart 侧
// 落点——信封文件操作收走与落盘、注入快照、hiker://files/ 取址
// 解析成本地代理地址、lazy 媒体对象归一与 toast 归一、组装脚本
// 的 input 改写承接。JS 侧语义（saveFile/getPath/readFile 本体）
// 由本批 Node 台实测（见报告），这里测 Dart 侧管道。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_js_prelude.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/services/drama_site_content.dart';

Map<String, dynamic> _envelope({
  List<dynamic> items = const [],
  List<dynamic>? files,
  Object? lazy,
  List<dynamic>? toasts,
}) => {
  '__hkEnvelope': 1,
  'vars': <String, dynamic>{},
  'items': items,
  'files': ?files,
  'lazy': ?lazy,
  'toasts': ?toasts,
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

HaikuoSiteContentClient _client(
  _Eval eval, {
  required String id,
  Directory? filesRoot,
}) {
  final program = HaikuoProgram(
    id: id,
    name: '文件批测试规则',
    rawJson: jsonEncode({
      'title': '文件批测试规则',
      'url': 'hiker://empty##fyclass##fypage',
      'find_rule': 'js:setResult([])',
      'detail_find_rule': 'js:setResult([])',
      'searchFind': 'js:setResult([])',
    }),
    url: 'hiker://empty##fyclass##fypage',
  );
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: eval.call,
    varsStore: HaikuoVarsStore(),
    filesRoot: filesRoot,
  );
}

const _lazyEpA =
    'https://example.com/a@lazyRule=.js:(function (input) { return input; })("https://example.com/a")';
const _lazyEpB =
    'https://example.com/b@lazyRule=.js:(function (input) { return input; })("https://example.com/b")';
const _playlist = '#EXTM3U\n#EXTINF:6.0,\nhttps://cdn.example.com/seg1.ts?token=q\n';

Future<String> _getBody(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    return await response.transform(utf8.decoder).join();
  } finally {
    client.close();
  }
}

void main() {
  group('saveFile 信封落点与 hiker://files/ 取址', () {
    test('lazy 存文件后返回虚拟址：解析成本地代理地址且内容可取', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'jhs_t.m3u8', 'content': _playlist},
            ],
            lazy: 'hiker://files/jhs_t.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t1');
      final source = await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      expect(source.url, startsWith('http://127.0.0.1:'));
      expect(source.url, endsWith('/jhs_t.m3u8'));
      expect(await _getBody(source.url), _playlist);
    });

    test('直接虚拟址（带子目录与 ##原址尾巴）按 basename 解析', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'jhs_t.m3u8', 'content': _playlist},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t2');
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      final source = await client.playSource(
        const DramaSiteEpisode(
          videoId:
              'hiker://files/cache/jhs_t.m3u8##https://origin.example.com/x',
          title: '第1集',
        ),
      );
      expect(source.url, endsWith('/jhs_t.m3u8'));
      expect(await _getBody(source.url), _playlist);
    });

    test('文件不存在如实报中文错，不假播', () async {
      final eval = _Eval((script) async => _envelope());
      final client = _client(eval, id: 'fileapi-t3');
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'hiker://files/ghost.m3u8',
            title: '第1集',
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('找不到了'),
          ),
        ),
      );
    });

    test('deleteFile 操作收走后虚拟址解析失败', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          if (script.contains('input = "https://example.com/a"')) {
            return _envelope(
              files: [
                {'op': 'save', 'name': 'jhs_t.m3u8', 'content': _playlist},
              ],
              lazy: 'https://cdn.example.com/direct.m3u8',
            );
          }
          return _envelope(
            files: [
              {'op': 'delete', 'name': 'jhs_t.m3u8'},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t4');
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpB, title: '第2集'),
      );
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'hiker://files/jhs_t.m3u8',
            title: '第1集',
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('落盘跨实例：新实例靠落盘读回并注入种子', () async {
      final root = await Directory.systemTemp.createTemp('hk_fileapi_');
      addTearDown(() async {
        try {
          await root.delete(recursive: true);
        } catch (_) {}
      });
      final eval1 = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'jhs_t.m3u8', 'content': _playlist},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client1 = _client(eval1, id: 'fileapi-t5', filesRoot: root);
      await client1.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      // 落盘实物：saved_files/jhs_t.m3u8 与运行页同一个落点。
      final onDisk = File('${root.path}/saved_files/jhs_t.m3u8');
      expect(await onDisk.exists(), isTrue);
      expect(await onDisk.readAsString(), _playlist);

      final eval2 = _Eval((script) async => _envelope());
      final client2 = _client(eval2, id: 'fileapi-t5', filesRoot: root);
      final source = await client2.playSource(
        const DramaSiteEpisode(
          videoId: 'hiker://files/jhs_t.m3u8',
          title: '第1集',
        ),
      );
      expect(await _getBody(source.url), _playlist);
      // 种子注入：新实例任意一轮普通求值的组装脚本带文件内容。
      await client2.search('关键词');
      final assembled = eval2.scripts.last;
      expect(assembled, contains('__HK_FILES_SEED'));
      expect(assembled, contains('jhs_t.m3u8'));
      expect(assembled, contains('seg1.ts?token=q'));
    });
  });

  group('lazy 归一（原版表对齐）', () {
    test('媒体对象形 {url, headers} 整包承接', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            lazy: {
              'url': 'https://cdn.example.com/v.m3u8',
              'headers': {'Referer': 'https://example.com/'},
            },
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t6');
      final source = await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      expect(source.url, 'https://cdn.example.com/v.m3u8');
      expect(source.headers['Referer'], 'https://example.com/');
    });

    test('媒体对象形单数 header 键同样承接', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            lazy: {
              'url': 'https://cdn.example.com/v2.m3u8',
              'header': {'User-Agent': 'UA-X'},
            },
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t7');
      final source = await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      expect(source.url, 'https://cdn.example.com/v2.m3u8');
      expect(source.headers['User-Agent'], 'UA-X');
    });

    test('无返回值但 toast：文案作失败原因抛出', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(toasts: ['这一集是网站会员专享']);
        }
        return _envelope();
      });
      final client = _client(eval, id: 'fileapi-t8');
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('会员专享'),
          ),
        ),
      );
    });

    test('组装脚本含 input 改写承接（无返回值时改写值即地址）', () {
      final assembled = buildHaikuoEvalScript(
        cryptoFactorySource: '',
        vars: const {},
        myUrl: 'https://example.com/a',
        page: 1,
        cls: '',
        rule: const {},
        lazyCode: 'input = input + "?t=1";',
        lazyInput: 'https://example.com/a',
      );
      expect(assembled, contains('__HK_INPUT0'));
      expect(assembled, contains('__HK_LAZY_VALUE = input'));
    });

    test('haikuoParsePlayJson 媒体对象形与 urls 形分工', () {
      final obj = haikuoParsePlayJson(
        '{"url":"https://a.example.com/b.m3u8","header":{"X":"1"}}',
      );
      expect(obj, isNotNull);
      expect(obj!['urls'], ['https://a.example.com/b.m3u8']);
      expect(obj['headers'], {'X': '1'});
      final arr = haikuoParsePlayJson(
        '{"urls":["https://a.example.com/c.m3u8"],"names":["线路1"]}',
      );
      expect(arr!['urls'], ['https://a.example.com/c.m3u8']);
      expect(haikuoParsePlayJson('{"foo":1}'), isNull);
      expect(haikuoNormalizePlayObject({'url': '  '}), isNull);
    });

  });

  group('内容类型', () {
    test('haikuoSavedFileMime 按后缀分工', () {
      expect(haikuoSavedFileMime('a.m3u8'), 'application/vnd.apple.mpegurl');
      expect(haikuoSavedFileMime('a.txt'), 'text/plain');
      expect(haikuoSavedFileMime('a.bin'), 'application/octet-stream');
    });
  });
}
