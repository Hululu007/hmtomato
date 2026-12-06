// 二期剪贴板口径：三条护栏（同内容只弹一次已由一期测试覆盖，
// 这里补自复制不回弹、已导入不重复弹）＋全局监听任意页面可弹
// ＋多条口令弹批量窗（列条目、全部导入、中文汇总）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_clipboard.dart';
import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/hiker_sites.dart';

String _shareCode(String title, {String marker = ''}) {
  final programs = HaikuoCodec.parseText(
    jsonEncode({
      'title': title,
      'type': 'video',
      'url': 'hiker://empty##fyclass##fypage',
      'col_type': 'movie_3',
      'find_rule': 'js:\n/*$marker*/\nsetResult([]);',
    }),
  );
  return HaikuoCodec.buildShareCode(programs.single);
}

/// 真异步等待：文件 IO 是真异步，runAsync 与 pump 交替推进。
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 60 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Directory rootDir;
  late HaikuoStore store;
  late InMemoryHaikuoClipboardSeenStore seen;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rootDir = Directory.systemTemp.createTempSync('hiker_phase2_clip');
    store = HaikuoStore(rootOverride: rootDir);
    seen = InMemoryHaikuoClipboardSeenStore();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
  });

  void mockClipboard(String text) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') return {'text': text};
          if (call.method == 'Clipboard.setData') return null;
          return null;
        });
  }

  Future<BuildContext> pumpPlainPage(WidgetTester tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('设置')),
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const Center(child: Text('普通页面'));
            },
          ),
        ),
      ),
    );
    return hostContext;
  }

  testWidgets('护栏二：App 自己复制的口令不回弹', (tester) async {
    final code = _shareCode('自复制规则');
    mockClipboard(code);
    final context = await pumpPlainPage(tester);
    // 复制点先行登记（分享/复制口令时调用），随后检测查到同一
    // 内容必须直接放行、不弹窗。
    await markHaikuoSelfCopiedText(code, seenStore: seen);
    final result = await maybePromptHaikuoClipboardImport(
      context,
      store: store,
      seenStore: seen,
    );
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(
      find.byKey(const ValueKey('hiker-clipboard-confirm')),
      findsNothing,
    );
    expect(await tester.runAsync(() => store.list()), isEmpty);
  });

  testWidgets('护栏三：口令里的规则已导入过，不重复弹', (tester) async {
    final code = _shareCode('已在库规则');
    await tester.runAsync(() => store.importText(code));
    expect(await tester.runAsync(() => store.list()), hasLength(1));
    mockClipboard(code);
    final context = await pumpPlainPage(tester);
    // seen 是全新的（摘要没见过这段文本）：拦住它的只能是护栏三。
    // 注意：不能裸 await——护栏三要读仓库（真 IO），在假时钟区
    // 里裸等真 IO 的完成通知会死锁；用竞速＋runAsync 推进。
    bool? result;
    final future = maybePromptHaikuoClipboardImport(
      context,
      store: store,
      seenStore: seen,
    ).then((value) => result = value);
    await _until(tester, () => result != null);
    await future;
    expect(result, isFalse);
    expect(
      find.byKey(const ValueKey('hiker-clipboard-confirm')),
      findsNothing,
    );
  });

  testWidgets('自动导入：查到直接导，不弹窗，多条一起导并给汇总', (tester) async {
    final text =
        '小程序：甲站\n${_shareCode('规则甲')}\n'
        '小程序：乙站\n${_shareCode('规则乙')}';
    mockClipboard(text);
    final context = await pumpPlainPage(tester);
    bool? done;
    final future = maybePromptHaikuoClipboardImport(
      context,
      store: store,
      seenStore: seen,
    ).then((value) => done = value);
    await _until(tester, () => done != null);
    await future;
    expect(done, isTrue);
    expect(
      find.byKey(const ValueKey('hiker-clipboard-list')),
      findsNothing,
      reason: '自动导入模式不许再弹批量确认窗',
    );
    expect(
      find.byKey(const ValueKey('hiker-clipboard-confirm')),
      findsNothing,
    );
    final stored = await tester.runAsync(() => store.list());
    expect(stored!.map((p) => p.name), containsAll(['规则甲', '规则乙']));
    expect(find.textContaining('成功导入 2 条'), findsWidgets);
  });

  testWidgets('手动模式（autoImport: false）仍弹确认窗', (tester) async {
    final code = _shareCode('手动确认规则');
    mockClipboard(code);
    final context = await pumpPlainPage(tester);
    final future = maybePromptHaikuoClipboardImport(
      context,
      store: store,
      seenStore: seen,
      autoImport: false,
    ).then((value) => value);
    await _until(
      tester,
      () => find
          .byKey(const ValueKey('hiker-clipboard-confirm'))
          .evaluate()
          .isNotEmpty,
    );
    expect(
      find.byKey(const ValueKey('hiker-clipboard-confirm')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('hiker-clipboard-confirm-cancel')),
    );
    await tester.pumpAndSettle();
    expect(await future, isFalse);
  });

  testWidgets('全局监听：停在任意普通页面，回前台检测到口令自动导入', (
    tester,
  ) async {
    final code = _shareCode('全局弹窗规则');
    mockClipboard(code);
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              pageContext = context;
              return const Center(child: Text('随便哪个页面'));
            },
          ),
        ),
      ),
    );
    HaikuoClipboardMonitor.instance.install(
      contextProvider: () => pageContext,
      store: store,
      seenStore: seen,
    );
    // 安装时的首帧检查即导入（冷启场景）：自动导入模式下不弹窗，
    // 规则直接进仓库。入存储是多步真 IO，runAsync / pump 交替推进。
    var names = <String>[];
    for (var i = 0; i < 60 && names.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final stored = await tester.runAsync(() => store.list()) ?? const [];
      names = [for (final program in stored) program.name];
    }
    expect(
      find.byKey(const ValueKey('hiker-clipboard-confirm')),
      findsNothing,
      reason: '全局监听也走自动导入，不再弹确认窗',
    );
    expect(names, contains('全局弹窗规则'));
  });
}
