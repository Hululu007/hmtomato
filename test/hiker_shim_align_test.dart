// 承接面补齐批（2026-12-06）新增断言：垫片路径规范化对齐他家口径
// 后，Dart 侧管道按「保留子路径」的键收发——信封文件操作以全路径
// 键入内存、hiker://files/<子路径> 取址命中、违规键（.. 段）在
// 收走与取址两处都被拦。JS 侧规范化语义（data/ 前缀、抛错、NUL、
// 512 字节、违禁字符）由本批 Node 台探针实测（见报告）。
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
    name: '承接面测试规则',
    rawJson: jsonEncode({
      'title': '承接面测试规则',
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
const _playlist = '#EXTM3U\n#EXTINF:6.0,\nhttps://cdn.example.com/seg1.ts?token=<redacted>\n';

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
  group('子路径键（规范化对齐后）', () {
    test('lazy 以子路径键存文件、按同址取回播放', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'cache/jhs_s.m3u8', 'content': _playlist},
            ],
            lazy: 'hiker://files/cache/jhs_s.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'shim-t1');
      final source = await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      expect(source.url, startsWith('http://127.0.0.1:'));
      expect(source.url, endsWith('/jhs_s.m3u8'));
      expect(await _getBody(source.url), _playlist);
    });

    test('data/ 前缀键（裸名存）按同址可取', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'data/memo.txt', 'content': 'hello'},
            ],
            lazy: 'hiker://files/data/memo.txt',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'shim-t2');
      final source = await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      expect(await _getBody(source.url), 'hello');
    });

    test('跨形态引用：扁平存、子路径址取，basename 兜底命中', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': 'jhs_s.m3u8', 'content': _playlist},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'shim-t3');
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      final source = await client.playSource(
        const DramaSiteEpisode(
          videoId: 'hiker://files/cache/jhs_s.m3u8##https://origin.example.com/x',
          title: '第1集',
        ),
      );
      expect(await _getBody(source.url), _playlist);
    });

    test('违规键：信封 .. 段被丢弃、取址 .. 段报中文错', () async {
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          return _envelope(
            files: [
              {'op': 'save', 'name': '../evil.m3u8', 'content': _playlist},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'shim-t4');
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'hiker://files/../evil.m3u8',
            title: '第1集',
          ),
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'hiker://files/evil.m3u8',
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

    test('子路径键 delete 后取址失败', () async {
      var call = 0;
      final eval = _Eval((script) async {
        if (script.contains('__HK_LAZY_SET')) {
          call++;
          if (call == 1) {
            return _envelope(
              files: [
                {'op': 'save', 'name': 'rules/memo.txt', 'content': 'x'},
              ],
              lazy: 'https://cdn.example.com/direct.m3u8',
            );
          }
          return _envelope(
            files: [
              {'op': 'delete', 'name': 'rules/memo.txt'},
            ],
            lazy: 'https://cdn.example.com/direct.m3u8',
          );
        }
        return _envelope();
      });
      final client = _client(eval, id: 'shim-t5');
      await client.playSource(
        const DramaSiteEpisode(videoId: _lazyEpA, title: '第1集'),
      );
      final ok = await client.playSource(
        const DramaSiteEpisode(
          videoId: 'hiker://files/rules/memo.txt',
          title: '第1集',
        ),
      );
      expect(await _getBody(ok.url), 'x');
      await client.playSource(
        const DramaSiteEpisode(
          videoId:
              'https://example.com/b@lazyRule=.js:(function (input) { return input; })("https://example.com/b")',
          title: '第2集',
        ),
      );
      await expectLater(
        client.playSource(
          const DramaSiteEpisode(
            videoId: 'hiker://files/rules/memo.txt',
            title: '第1集',
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('prelude 承接面守卫', () {
    test('本批补齐的 API 面都在出厂 prelude 里', () {
      for (final needle in [
        'getCode = getResCode',
        'postRequest = post',
        'requirejs = \$.require',
        'chain.select = function',
        'chain.input = function',
        '\$.importRequire = function',
        'updateItem = function',
        'findItem = function',
        'addItemAfter = function',
        'deleteItemByCls = function',
        '__hkFilePath',
        'Thread',
        'sleep: function',
        'putVar2 = function',
        '\$.hiker = window',
      ]) {
        expect(haikuoJsPrelude, contains(needle), reason: '缺：$needle');
      }
    });
  });
}
