// 头号验收场景（用户 2026-12-05 18:25 真机实报）：手动粘贴整段
// 多条口令进导入入口 → 逐条导入 → 规则确实出现在站点列表
// 插件区、且点得开。夹具照用户给的真实成段格式：9 条
// （桃色书屋/JavMenu/藏精阁/HBook/黄文阁/刘备文/PornTube×2/
// 涩涩小说），同名 PornTube 后者胜出，最终 8 条入列。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';
import 'package:fqapp/widgets/site_import_flow.dart';

String _shareCode(String title, {String marker = ''}) {
  final programs = HaikuoCodec.parseText(
    jsonEncode({
      'title': title,
      'type': 'video',
      'url': 'hiker://empty##fyclass##fypage',
      'col_type': 'movie_3',
      'class_name': '全部',
      'class_url': 'all',
      'find_rule': 'js:\n/*$marker*/\nsetResult([]);',
    }),
  );
  return HaikuoCodec.buildShareCode(programs.single);
}

/// 用户样本的成段文本：段头「小程序：名称」＋口令，一共 9 条，
/// PornTube 出现两次（不同口令，后者胜出）。
String _nineSegmentText() {
  final segments = <(String, String)>[
    ('桃色书屋', ''),
    ('JavMenu', ''),
    ('藏精阁', ''),
    ('HBook', ''),
    ('黄文阁', ''),
    ('刘备文', ''),
    ('PornTube', 'PTV1'),
    ('PornTube', 'PTV2'),
    ('涩涩小说', ''),
  ];
  final buffer = StringBuffer('分享一批小程序口令：');
  for (final (name, marker) in segments) {
    buffer
      ..writeln()
      ..writeln('小程序：$name')
      ..writeln(_shareCode(name, marker: marker));
  }
  return buffer.toString();
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  // 批量导入是逐条真 IO：每条都要在 runAsync 窗口里走完几轮
  // 读写，9 条累计不短——窗口给足（200 轮、每轮真异步 100ms），
  // 条件一满足立即停，不靠固定等待。
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

bool _hasKey(String key) =>
    find.byKey(ValueKey(key)).evaluate().isNotEmpty;

void main() {
  late Directory rootDir;
  late HaikuoStore store;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rootDir = Directory.systemTemp.createTempSync('hiker_paste_flow');
    store = HaikuoStore(rootOverride: rootDir);
  });

  tearDown(() {
    if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
  });

  testWidgets('粘贴整段 9 条口令：批量导入、8 条进插件区、同名后者胜出', (
    tester,
  ) async {
    SiteImportFlowResult? flowResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  flowResult = await runSiteImportFlow(
                    context,
                    includeHikerRoute: true,
                    haikuoStoreOverride: store,
                  );
                },
                child: const Text('导入站点'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('导入站点'));
    await _until(tester, () => _hasKey('site-import-route-hiker'));
    await tester.tap(find.byKey(const ValueKey('site-import-route-hiker')));
    await _until(tester, () => _hasKey('hiker-import-route-code'));
    await tester.tap(find.byKey(const ValueKey('hiker-import-route-code')));
    await _until(tester, () => _hasKey('hiker-import-text-field'));
    await tester.enterText(
      find.byKey(const ValueKey('hiker-import-text-field')),
      _nineSegmentText(),
    );
    await tester.tap(find.byKey(const ValueKey('hiker-import-text-ok')));

    // 完成框：批量汇总（9 条全成、同名替换点名）。
    await _until(tester, () => _hasKey('site-import-message-dialog'));
    expect(
      find.byKey(const ValueKey('site-import-message-dialog')),
      findsOneWidget,
    );
    expect(find.textContaining('成功导入 9 条'), findsWidgets);
    expect(find.textContaining('已替换同名规则 PornTube'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('site-import-message-ok')));
    await _until(tester, () => flowResult != null);
    expect(flowResult!.importedSiteIds.toSet(), hasLength(8));

    // 决定性断言：插件区条目表（站点列表插件区的同一份数据源）
    // 恰好 8 条、名字逐个对平。
    final entries = await tester.runAsync(
      () => hikerPluginZoneEntries(store: store),
    );
    expect(entries, hasLength(8));
    expect(
      entries!.map((e) => e.name).toSet(),
      {
        '桃色书屋',
        'JavMenu',
        '藏精阁',
        'HBook',
        '黄文阁',
        '刘备文',
        'PornTube',
        '涩涩小说',
      },
    );

    // 同名 PornTube 是后导入的新版。
    final pornEntry = entries.singleWhere((e) => e.name == 'PornTube');
    final porn = await tester.runAsync(
      () => hikerProgramForSiteId(pornEntry.id, store: store),
    );
    expect(porn, isNotNull);
    expect(porn!.rawJson, contains('PTV2'));
    expect(porn.rawJson, isNot(contains('PTV1')));

    // 每条都点得开：按站点 id 能取回规则本体；视频规则还能
    // 建出壳内客户端（选站后落主浏览面的前提）。
    for (final entry in entries) {
      final program = await tester.runAsync(
        () => hikerProgramForSiteId(entry.id, store: store),
      );
      expect(program, isNotNull, reason: '${entry.name} 取不回规则');
    }
    final client = await tester.runAsync(
      () => haikuoClientForSiteId(pornEntry.id, store: store),
    );
    expect(client, isNotNull, reason: 'PornTube 应可壳内打开');
  });
}
