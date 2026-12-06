import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/services/local_file_import.dart';

/// 海阔规则 JSON（用户 2026-12-06 给的 7 份真规则）：
/// 1) 解析器必须认成小程序条目；
/// 2) class_name/class_url 必须逐条变成壳分类（数量与原文件一致）；
/// 3) 列表 MY_URL 必须按 ##分类##页 拼对；
/// 4) 本地/外部打开导入的分流必须把这类 .json 认成海阔规则
///    （修复前它被当成「无法识别的 JSON」整单退掉）。
void main() {
  final dir = Directory('test/fixtures/hiker');
  final files =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('夹具齐全', () {
    expect(files.length, 7);
  });

  for (final file in files) {
    final name = file.uri.pathSegments.last;
    final text = file.readAsStringSync();
    final map = jsonDecode(text) as Map<String, dynamic>;

    test('$name 解析成一条规则', () {
      final programs = HaikuoCodec.parseText(text, origin: '文件');
      expect(programs.length, 1, reason: '$name 应解析出恰好一条');
      expect(programs.single.name, map['title']);
      expect(programs.single.rawJson.isNotEmpty, isTrue);
    });

    test('$name 分类逐条落地且列表地址拼对', () {
      final program = HaikuoCodec.parseText(text, origin: '文件').single;
      final rule = HaikuoRuleData.tryParse(program);
      expect(rule, isNotNull);
      final names = '${map['class_name']}'.split('&');
      final urls = '${map['class_url']}'.split('&');
      expect(urls.length, names.length, reason: '$name 分类名与值数量应一致');
      expect(rule!.classes.length, names.length);
      for (var i = 0; i < names.length; i++) {
        expect(rule.classes[i].name, names[i].trim());
        expect(rule.classes[i].id, urls[i].trim());
      }
      expect(rule.findRuleIsJs, isTrue, reason: '$name find_rule 是 js 脚本');
      expect(rule.searchUrl.isNotEmpty, isTrue);
      final firstCls = urls.first.trim();
      expect(
        haikuoCatalogUrl(rule, firstCls, 1),
        'hiker://empty##$firstCls##1',
        reason: '$name 列表 MY_URL 应按 fyclass/fypage 模板拼',
      );
    });

    test('$name 本地文件分流认成海阔规则', () {
      final kind = classifyLocalImportFile(name, text);
      expect(kind, LocalImportKind.jsonHiker);
    });
  }
}
