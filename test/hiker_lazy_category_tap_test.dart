// 分类条只出「全部」的第三条根因（Jable 型）：一级分类是
// `$('#flags#').lazyRule(fn, arg)` 生成的按钮，地址里没有分类 id，
// 只有一段 @lazyRule= 代码。改前 _navCategoryOf 认不出这种地址，
// 整条被判成「不是分类入口」，分类条只剩一颗「全部」。
// 改后：收割时认这种按钮（名字取 title、动作存起来），
// 选分类时把那一下点击原样重放（规则里是 putMyVar 换分类 + 刷新）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

const _tapCode =
    ".js:(function (s) {\n putMyVar('jb_cat', s); putMyVar('jb_page', '1'); "
    'refreshPage(true);\n return "hiker://empty";\n})';

/// 首页输出：3 颗 lazyRule 型分类钮 + 2 张卡片。
class _LazyEval {
  final List<String> scripts = [];

  Future<dynamic> call(String script, {int timeoutMs = 30000}) async {
    scripts.add(script);
    return {
      '__hkEnvelope': 1,
      'vars': <String, dynamic>{'jb_cat': '2'},
      'items': <dynamic>[
        for (final name in ['新片優先', '有碼', '無碼'])
          {
            'title': '✓ $name',
            'url': '#noLoading##noRecordHistory#@lazyRule=$_tapCode("0")',
            'col_type': 'scroll_button',
          },
        {
          'title': 'IDPC-015 不当解雇',
          'url': 'hiker://page/play?url=https://jable.tv/videos/idpc-015/',
          'col_type': 'movie_1',
        },
        {
          'title': 'IDPC-016 别的一条',
          'url': 'hiker://page/play?url=https://jable.tv/videos/idpc-016/',
          'col_type': 'movie_1',
        },
      ],
    };
  }
}

HaikuoSiteContentClient _client(_LazyEval fake) {
  final raw = {
    'name': 'Jable 测试',
    'url': 'https://jable.tv',
    'find_rule': 'js:setResult(__hkHome());',
    'class_name': '全部',
    'class_url': '全部',
  };
  final program = HaikuoCodec.parseText(jsonEncode(raw)).single;
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: fake.call,
    varsStore: HaikuoVarsStore(),
  );
}

void main() {
  test('lazyRule 型分类钮能收成分类条（不再只剩「全部」）', () async {
    final fake = _LazyEval();
    final client = _client(fake);
    final got = await client.categories();
    expect(got.map((c) => c.name), ['新片優先', '有碼', '無碼']);
    expect(got.first.id, startsWith('hknav:'));
    // 卡片不混进分类条
    expect(got.any((c) => c.name.contains('IDPC')), isFalse);
  });

  test('选中分类钮时把那次点击重放（lazyRule 代码进脚本）', () async {
    final fake = _LazyEval();
    final client = _client(fake);
    final cats = await client.categories();
    fake.scripts.clear();
    await client.catalog(cats[1].id, 1);
    expect(fake.scripts, isNotEmpty);
    expect(fake.scripts.first, contains('__HK_LAZY_SET = false'));
    expect(fake.scripts.first, contains('jb_cat'));
  });

  test('「全部」不重放点击，直接跑首页', () async {
    final fake = _LazyEval();
    final client = _client(fake);
    await client.categories();
    fake.scripts.clear();
    await client.catalog('all', 1);
    expect(fake.scripts, hasLength(1));
    // lazyCode 形态才会注入 input + 重放代码，普通目录不带
    expect(fake.scripts.first.contains('__HK_LAZY_SET = false'), isFalse);
  });
}
