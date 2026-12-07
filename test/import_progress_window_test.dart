// 导入进度窗「收起 — 留迷你条 — 点回来」与落点硬盘图标
// （2026-12-07 用户令）：
//
// ① 标题栏那个圆圈（地球）换成硬盘：数据落到本机，不是传到网上；
// ② 窗能最小化，导入在后台接着跑，主界面留一条 XP 任务栏风格的小条，
//    点一下把窗唤回来；任务走到终局，小条自己撤掉，不留一条点开是
//    「已经结束」的死条。

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/actress/import_job_service.dart';
import 'package:fqapp/actress/import_progress_window.dart';
import 'package:fqapp/widgets/xp/import_progress_mini_bar.dart';
import 'package:fqapp/widgets/xp/xp_import_progress_dialog.dart';
import 'package:fqapp/widgets/xp/xp_window_kit.dart';

ImportJobState running({double fraction = 0, String? kind = 'actress'}) =>
    ImportJobState(
      phase: ImportJobPhase.running,
      sourceName: 'actress-db-20261207.sql',
      progress: ImportJobProgress(
        kind: kind ?? 'actress',
        phaseLabel: '正在导入',
        statements: 72885,
        fraction: fraction,
      ),
    );

void main() {
  group('窗口状态机', () {
    test('任务在跑、没最小化 → 该自动弹窗，不该出迷你条', () {
      final c = ImportProgressWindowController();
      expect(c.shouldAutoOpen(running()), isTrue);
      expect(c.shouldShowMiniBar(running()), isFalse);
    });

    test('最小化：窗收起、迷你条出现、自动弹窗停住', () {
      final c = ImportProgressWindowController()..markDialogOpened();
      expect(c.shouldAutoOpen(running()), isFalse);

      var notified = 0;
      c.addListener(() => notified++);
      c.minimize(running());

      expect(c.minimized, isTrue);
      expect(c.dialogOpen, isFalse);
      expect(c.shouldAutoOpen(running()), isFalse);
      expect(c.shouldShowMiniBar(running()), isTrue);
      expect(notified, 1);
    });

    test('点回来：清最小化，交给调用方弹窗', () {
      final c = ImportProgressWindowController()..minimize(running());
      c.restore();
      expect(c.minimized, isFalse);
      expect(c.shouldAutoOpen(running()), isTrue);
      expect(c.shouldShowMiniBar(running()), isFalse);
    });

    test('任务已经停了就不记最小化（没有可唤醒的东西）', () {
      final c = ImportProgressWindowController();
      c.minimize(const ImportJobState(phase: ImportJobPhase.succeeded));
      expect(c.minimized, isFalse);
      expect(c.shouldShowMiniBar(running()), isFalse);
    });

    test('任务终局归零：迷你条不再挂着', () {
      final c = ImportProgressWindowController()..minimize(running());
      c.reset();
      expect(c.minimized, isFalse);
      expect(c.shouldShowMiniBar(running()), isFalse);
      expect(c.shouldAutoOpen(running()), isTrue);
    });

    test('已经合上的窗再合一次不重复通知', () {
      final c = ImportProgressWindowController()..minimize(running());
      var notified = 0;
      c.addListener(() => notified++);
      c.minimize(running());
      expect(notified, 0);
    });
  });

  group('迷你条', () {
    test('文案带百分比；进度未知时不硬编数字', () {
      expect(
        ImportProgressMiniBar.labelFor(running(fraction: 0.66)),
        '正在导入数据库 66%',
      );
      expect(ImportProgressMiniBar.labelFor(running()), '正在导入数据库');
      expect(
        ImportProgressMiniBar.labelFor(running(fraction: 1)),
        '正在导入数据库',
      );
    });

    testWidgets('点一下就回调（把窗唤回来）', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImportProgressMiniBar(
                state: running(fraction: 0.42),
                onOpen: () => opened++,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('xp-import-mini-bar')), findsOneWidget);
      expect(find.textContaining('42%'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('xp-import-mini-bar')));
      await tester.pump();
      expect(opened, 1);
    });
  });

  testWidgets('进度窗：点「—」收起窗、不发取消请求', (tester) async {
    final job = ValueNotifier<ImportJobState>(running(fraction: 0.3));
    addTearDown(job.dispose);

    var cancelCalls = 0;
    var minimizeCalls = 0;
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => XpImportProgressDialog(
                    job: job,
                    onCancel: () => cancelCalls++,
                    onMinimize: () => minimizeCalls++,
                  ),
                ).then((_) => closed = true),
                child: const Text('开窗'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开窗'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('正在导入数据库'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('xp-import-minimize')));
    await tester.pumpAndSettle();

    expect(minimizeCalls, 1);
    expect(cancelCalls, 0, reason: '收起 ≠ 取消，任务要接着跑');
    expect(closed, isTrue);
    expect(find.text('正在导入数据库'), findsNothing);
  });

  testWidgets('进度窗：任务停了自己关窗，不停在最小化态', (tester) async {
    final job = ValueNotifier<ImportJobState>(running(fraction: 0.9));
    addTearDown(job.dispose);
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => XpImportProgressDialog(
                    job: job,
                    onCancel: () {},
                    onMinimize: () {},
                  ),
                ).then((_) => closed = true),
                child: const Text('开窗'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开窗'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    job.value = const ImportJobState(
      phase: ImportJobPhase.succeeded,
      message: '导入成功',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(find.text('正在导入数据库'), findsNothing);
  });

  group('硬盘图标', () {
    test('两种状态都能画出来（不抛异常，有像素落下）', () async {
      for (final active in [false, true]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        paintXpDiskIcon(
          canvas,
          const Rect.fromLTWH(0, 0, 40, 30),
          active: active,
        );
        final image = recorder.endRecording().toImageSync(40, 30);
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var opaque = 0;
        for (var i = 3; i < data.lengthInBytes; i += 4) {
          if (data.getUint8(i) > 0) opaque++;
        }
        expect(opaque, greaterThan(400), reason: 'active=$active');
      }
    });

    test('灯亮与灯灭画出来不一样（画笔画的是状态，不是同一张）', () {
      expect(
        const XpDiskIconPainter(active: true).shouldRepaint(
          const XpDiskIconPainter(active: false),
        ),
        isTrue,
      );
      expect(
        const XpDiskIconPainter(active: true).shouldRepaint(
          const XpDiskIconPainter(active: true),
        ),
        isFalse,
      );
    });
  });
}
