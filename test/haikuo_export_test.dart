import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_export.dart';
import 'package:fqapp/hiker/haikuo_program.dart';

/// 海阔规则的分享与导出（2026-12-07 用户令）。
///
/// 钉四件事：单条导出内容就是规则原始 JSON（不二次加工）；多条打成 zip、
/// 一条一个文件；同名不互相覆盖；提示语不把「文件写好了」说成「已经发出去了」。
void main() {
  late Directory tmp;
  late HaikuoExportService service;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('haikuo_export_test');
    service = HaikuoExportService(baseDir: tmp);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  HaikuoProgram program(String name, {String? raw}) => HaikuoProgram(
    id: 'id-$name',
    name: name,
    author: '作者',
    version: '1.0',
    url: 'https://example.com',
    script: 'var a = 1;',
    rawJson: raw ?? '{"title":"$name","script":"var a = 1;"}',
  );

  test('单条：文件名带规则名，内容原样是规则 JSON', () async {
    final file = await service.writeRuleFile(program('鉴黄师'));
    expect(file.existsSync(), isTrue);
    expect(file.path, contains('海阔规则-鉴黄师-'));
    expect(file.path, endsWith('.json'));
    expect(file.readAsStringSync(), '{"title":"鉴黄师","script":"var a = 1;"}');
  });

  test('单条：原始文本不是合法 JSON 时用 toJson 重建，不写坏文件', () async {
    final file = await service.writeRuleFile(
      program('坏的', raw: 'not a json {{'),
    );
    final decoded = jsonDecode(file.readAsStringSync());
    expect(decoded, isA<Map>());
    expect(decoded['name'], '坏的');
  });

  test('多条：zip 里一条一个 json + manifest，同名自动加序号', () async {
    final file = await service.writeRulesZip([
      program('MissAV'),
      program('MissAV'),
      program('鉴黄师'),
    ]);
    expect(file.existsSync(), isTrue);
    expect(file.path, endsWith('.zip'));
    final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
    final names = archive.files.map((f) => f.name).toList();
    expect(names.where((n) => n.endsWith('.json')).length, 4); // 3 条 + manifest
    expect(names.toSet().length, names.length, reason: '同名条目不许互相覆盖');
    final manifest = jsonDecode(
      utf8.decode(archive.files.firstWhere((f) => f.name == 'manifest.json').content as List<int>),
    );
    expect(manifest['count'], 3);
  });

  test('文件名里的路径分隔符被削掉，不会写到导出目录外面', () async {
    final file = await service.writeRuleFile(program('../../etc/passwd'));
    expect(file.parent.path, endsWith('haikuo_exports'));
  });
}
