import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 站点列表弹窗「批量选择 → 一键删除／卸载」（2026-12-06 用户令）：
/// 右上角进批量、点卡勾选而不关弹窗、全选/取消全选、底部计数、
/// 确认后执行并把行摘掉。内置站隐藏、导入站真删、海阔站卸载规则。

const _entries = <SiteGridEntry>[
  (
    id: 'b-video',
    name: '内置影视',
    zone: SiteGridZone.builtin,
    group: SiteGridGroup.video,
  ),
  (
    id: 'b-mid',
    name: '午夜内置',
    zone: SiteGridZone.builtin,
    group: SiteGridGroup.midnight,
  ),
  (
    id: 'i-video',
    name: '导入影视站',
    zone: SiteGridZone.import,
    group: SiteGridGroup.video,
  ),
];

class _Host extends StatefulWidget {
  const _Host({
    this.entries = _entries,
    this.initialZone = SiteGridZone.builtin,
    this.onDeleteSite,
    this.enablePluginZone = false,
  });

  final List<SiteGridEntry> entries;
  final SiteGridZone initialZone;
  final Future<bool> Function(SiteGridEntry entry)? onDeleteSite;
  final bool enablePluginZone;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String? picked;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Builder(
            builder: (buttonContext) => TextButton(
              onPressed: () async {
                final result = await showSiteGridDialog(
                  context: buttonContext,
                  sites: widget.entries,
                  initialZone: widget.initialZone,
                  onDeleteSite: widget.onDeleteSite,
                  enablePluginZone: widget.enablePluginZone,
                  enableHikerInPluginZone: widget.enablePluginZone,
                  onUninstallHiker: widget.enablePluginZone
                      ? (_) async => true
                      : null,
                  onShareHiker: widget.enablePluginZone
                      ? (_) async => null
                      : null,
                );
                setState(() => picked = result);
              },
              child: const Text('打开切换站点'),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pumpHost(WidgetTester tester, _Host host) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(host);
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.text('打开切换站点'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('site-grid-dialog')), findsOneWidget);
}

/// 确认后的收尾：底层是真的异步写盘（prefs/文件），虚拟时钟里用固定
/// 次数 pump 推进，不赌 settle（执行中还有进度圈在转）。
Future<void> _settleAfterAction(WidgetTester tester) async {
  // 批量删除底层是真异步写盘/读库：pump 只推虚拟时钟，IO 要给真时间，
  // 所以 runAsync 与 pump 交替推进。
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SourceRegistry.instance.debugResetForTest();
    supportDir = await Directory.systemTemp.createTemp('batch_ui_');
    // 站点库服务会读 resources/assets：不给 handler 请求会挂住，
    // 连带把批量删除的 await 链一起拖死。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            switch (call.method) {
              case 'getApplicationDocumentsDirectory':
              case 'getApplicationSupportDirectory':
              case 'getTemporaryDirectory':
                return supportDir.path;
              default:
                return null;
            }
          },
        );
  });

  tearDown(() async {
    SourceRegistry.instance.debugSqlStationsOverride = null;
    if (await supportDir.exists()) await supportDir.delete(recursive: true);
  });

  testWidgets('批量模式：勾选不关弹窗、全选按当前区、内置站走隐藏', (tester) async {
    await _pumpHost(
      tester,
      _Host(onDeleteSite: (entry) async => true),
    );
    await _openDialog(tester);

    // 进批量：底部操作条出现，计数为 0。
    expect(find.byKey(const ValueKey('site-grid-batch-count')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch')));
    await tester.pumpAndSettle();
    expect(find.text('批量管理'), findsOneWidget);
    expect(find.text('已选 0 个'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site-grid-batch-check-b-video')),
      findsOneWidget,
    );

    // 点全选（当前区内置站两个），弹窗不关。

    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('site-grid-dialog')), findsOneWidget);
    expect(find.text('已选 2 个'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 个'), findsOneWidget);

    // 选一个再删：确认框过后执行隐藏、行摘掉、退出批量。
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-delete')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('site-grid-batch-confirm')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('site-grid-batch-confirm-ok')),
    );
    await _settleAfterAction(tester);
    expect(SourceRegistry.instance.isBuiltinEnabled('b-video'), isFalse);
    expect(find.text('内置影视'), findsNothing);
    expect(find.byKey(const ValueKey('site-grid-batch-count')), findsNothing);
  });

  testWidgets('取消确认框不删任何站，仍留在批量模式', (tester) async {
    await _pumpHost(
      tester,
      _Host(onDeleteSite: (entry) async => true),
    );
    await _openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-delete')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('site-grid-batch-confirm-cancel')),
    );
    await tester.pumpAndSettle();
    expect(SourceRegistry.instance.isBuiltinEnabled('b-mid'), isTrue);
    expect(find.text('午夜内置'), findsOneWidget);
    expect(find.text('已选 2 个'), findsOneWidget);
  });

  testWidgets('导入区批量删除：确认文案点明导入站，执行后行摘掉', (tester) async {
    await _pumpHost(
      tester,
      _Host(
        initialZone: SiteGridZone.import,
        onDeleteSite: (entry) async => true,
      ),
    );
    await _openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-delete')));
    await tester.pumpAndSettle();
    expect(find.textContaining('删除 1 个导入站'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('site-grid-batch-confirm-ok')),
    );
    await _settleAfterAction(tester);
    expect(find.text('导入影视站'), findsNothing);
    expect(find.byKey(const ValueKey('site-grid-batch-count')), findsNothing);
  });

  testWidgets('插件区海阔站：批量勾选后真卸载规则', (tester) async {
    // 海阔仓库落在 mock 出来的文档目录下，先写一条规则进去；弹窗对账
    // 会按仓库重建插件区条目。
    final haikuoRoot = Directory('${supportDir.path}/haikuo');
    final store = HaikuoStore(rootOverride: haikuoRoot);
    await store.addAll([
      HaikuoProgram(id: 'p1', name: '海阔规则站', script: 'var a = 1;'),
    ]);

    await _pumpHost(
      tester,
      _Host(
        initialZone: SiteGridZone.plugin,
        enablePluginZone: true,
        onDeleteSite: (entry) async => true,
      ),
    );
    await _openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 个'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('site-grid-batch-delete')));
    await tester.pumpAndSettle();
    expect(find.textContaining('卸载 1 个海阔站'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('site-grid-batch-confirm-ok')),
    );
    await _settleAfterAction(tester);
    expect(await HaikuoStore(rootOverride: haikuoRoot).list(), isEmpty);
    expect(find.text('海阔规则站'), findsNothing);
  });
}
