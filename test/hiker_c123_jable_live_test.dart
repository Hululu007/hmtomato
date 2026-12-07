// C1/C2/C3 真规则台上复验：Jable **原规则**（未打规则侧补丁的
// 那份，jable_hiker_fix_20261206/ev/jable_rule.json）经真
// QuickJS 驱动（同批 qjsrun_jable＋快照 urlmap 回放）跑壳客户
// 端全链——15 分类可达、分类第 2 页与第 1 页不重复、搜索走
// 规则自家 search()。依赖外部工件，缺任一即 skip、不拦 CI。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

const _bench = '/home/hatch/workspace/jable_hiker_fix_20261206';

bool get _ready =>
    File('$_bench/sim/qjsrun_jable').existsSync() &&
    File('$_bench/ev/jable_rule.json').existsSync() &&
    File('$_bench/run/urlmap.tsv').existsSync();

String get _skipReason => _ready ? '' : '缺 Jable 审计批工件（规则/快照/驱动）';

Future<dynamic> _qjsEval(String script, {int timeoutMs = 30000}) async {
  final tmp = await Directory.systemTemp.createTemp('hk_c123_');
  try {
    final f = File('${tmp.path}/script.js');
    await f.writeAsString(script);
    final r = await Process.run(
      '$_bench/sim/qjsrun_jable',
      [f.path, '$timeoutMs'],
      environment: {'HK_URLMAP': '$_bench/run/urlmap.tsv'},
    ).timeout(Duration(milliseconds: timeoutMs + 60000));
    final decoded = jsonDecode('${r.stdout}'.trim());
    if (decoded is Map && decoded['result'] is Map) return decoded['result'];
    throw StateError('qjs 输出异常：${r.stderr}');
  } finally {
    await tmp.delete(recursive: true);
  }
}

HaikuoSiteContentClient _liveClient() {
  final program = HaikuoProgram(
    id: 'c123-jable-live',
    name: 'Jable',
    kind: HaikuoKind.rule,
    rawJson: File('$_bench/ev/jable_rule.json').readAsStringSync(),
  );
  return HaikuoSiteContentClient(
    program: program,
    rule: HaikuoRuleData.tryParse(program)!,
    evalFn: _qjsEval,
    varsStore: HaikuoVarsStore(),
  );
}

String? _slugOf(String id) =>
    RegExp(r'vod_id=([a-z0-9-]+)').firstMatch(id)?.group(1);

List<String> _clientSlugs(List<dynamic> items) => [
  for (final it in items)
    if (_slugOf('${(it as dynamic).id}') != null) _slugOf('${(it as dynamic).id}')!,
];

/// 快照 HTML 里视频链接的 slug 序（首次出现序，真值）。
List<String> _snapshotSlugs(String file) {
  final html = File('$_bench/ev/$file').readAsStringSync();
  final seen = <String>{};
  return [
    for (final m in RegExp(r'/videos/([a-z0-9-]+)/').allMatches(html))
      if (seen.add(m.group(1)!)) m.group(1)!,
  ];
}

/// 审计批台上结果文件里卡片的 slug 序（真值）。
List<String> _benchSlugs(String resultFile) {
  final d = jsonDecode(
    File('$_bench/run/$resultFile').readAsStringSync(),
  ) as Map;
  final items = (d['envelope']['result']['items'] as List?) ?? const [];
  return [
    for (final it in items)
      if (it is Map && _slugOf('${it['url'] ?? ''}') != null)
        _slugOf('${it['url']}')!,
  ];
}

void main() {
  test(
    'Jable 原规则：15 分类全可达（lazy 收割）',
    () async {
      final client = _liveClient();
      final cats = await client.categories();
      // 15 个真分类全可达且顺序一致即通过。他树收割无翻页钮排除
      // （C1 按审计跳过、已知缺口）：Jable 首页输出自带
      // 「下一页 ›」lazy 钮，会被多收成第 16 个分类，不影响
      // 15 分类本身的可达性；翻页项另案处理，本批不动收割。
      expect(
        cats.map((c) => c.name).toList(),
        containsAllInOrder([
          '新片優先', '熱度優先', '新作', '角色劇情', '中文字幕',
          '制服誘惑', '絲襪美腿', '直接開啪', '多P群交', '主奴調教',
          '男友視角', '凌辱快感', '盜攝偷拍', '無碼解放', '女同歡愉',
        ]),
      );
    },
    skip: _ready ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'Jable 原规则：中文字幕分类第 1/2 页不重复且与台上真值逐字一致',
    () async {
      final client = _liveClient();
      final cats = await client.categories();
      final zh = cats.firstWhere((c) => c.name == '中文字幕');
      final p1 = await client.catalog(zh.id, 1);
      final p2 = await client.catalog(zh.id, 2);
      expect(_clientSlugs(p1.items),
          _benchSlugs('cat04_chinese-subtitle_p1.result.json'));
      expect(_clientSlugs(p2.items),
          _benchSlugs('cat04_chinese-subtitle_p2.result.json'));
      expect(
        _clientSlugs(p2.items).toSet().intersection(_clientSlugs(p1.items).toSet()),
        isEmpty,
      );
      expect(p1.hasMore, isTrue);
    },
    skip: _ready ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'Jable 原规则：搜索走规则自家 search()，结果与台上真值一致',
    () async {
      final client = _liveClient();
      final items = await client.search('snos');
      expect(_clientSlugs(items), _snapshotSlugs('snap_search_snos.html'));
      expect(items, isNotEmpty);
    },
    skip: _ready ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
