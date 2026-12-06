// 影视区分类只出「全部」的那条回归：规则把 class_name 留成一颗
// 「全部」占位、真实分类在子页模块首页输出里（杏色吧型）。改前这里
// 见到 class_name 非空就直接返回，分类条永远只有一颗「全部」；
// 改后有真实分类才直接返回，只有占位时照样去收模块内分类。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

/// 模块首页输出：30 条导航条目（hiker://empty##cls##fypage）。
class _NavEval {
  _NavEval(this.cats);

  final List<(String, String)> cats;

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async => {
    '__hkEnvelope': 1,
    'vars': <String, dynamic>{},
    'items': [
      for (final c in cats)
        {
          'title': c.$2,
          'url': 'hiker://empty##${c.$1}##fypage',
          'col_type': 'scroll_button',
        },
    ],
  };
}

HaikuoSiteContentClient _clientWith(List<(String, String)> cats, String placeholder) {
  final raw = File(
    'test/fixtures/hiker_phase3_xingseba.json',
  ).readAsStringSync();
  final map = jsonDecode(raw) as Map<String, dynamic>;
  map['class_name'] = placeholder;
  map['class_url'] = placeholder;
  final program = HaikuoCodec.parseText(jsonEncode(map)).single;
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: _NavEval(cats).call,
    varsStore: HaikuoVarsStore(),
  );
}

void main() {
  test('class_name 只有一颗「全部」时，仍收模块内分类（不再只剩全部）', () async {
    final cats = <(String, String)>[
      for (var i = 0; i < 30; i++) ('${151 + i}', '分类${151 + i}'),
    ];
    final client = _clientWith(cats, '全部');
    final got = await client.categories();
    expect(got, hasLength(30));
    expect(got.map((c) => c.id), cats.map((c) => c.$1));
  });

  test('class_name 有真实分类时照旧直接用声明值，不去跑首页脚本', () async {
    final cats = <(String, String)>[
      for (var i = 0; i < 30; i++) ('${151 + i}', '分类${151 + i}'),
    ];
    final client = _clientWith(cats, '自拍&偷拍');
    final got = await client.categories();
    expect(got, hasLength(2));
    expect(got.map((c) => c.name), ['自拍', '偷拍']);
  });
}
