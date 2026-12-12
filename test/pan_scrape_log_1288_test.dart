import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/cloud_drive/pan_scrape_foreground.dart';
import 'package:fqapp/cloud_drive/pan_scrape_log.dart';

void main() {
  group('刮削日志（12.88）', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('pan-scrape-log-test-');
    });
    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    PanScrapeLog makeLog({int maxEntries = 10000, int maxBytes = 1 << 20}) =>
        PanScrapeLog(
          directoryProvider: () async => dir,
          now: () => DateTime(2026, 12, 12, 8, 30),
          maxEntries: maxEntries,
          maxBytes: maxBytes,
          keepBytes: 200,
        );

    test('未识别带文件名与原因落盘，导出带未识别计数', () async {
      final log = makeLog();
      await log.record(
        providerId: 'pan115',
        itemKey: 'pan115|pan115:f1',
        rawName: '某部没番号的片.mkv',
        result: 'unidentified',
        kind: 'film',
        reason: '提不到番号，按片名查不到数据',
      );
      await log.record(
        providerId: 'pan115',
        itemKey: 'pan115|pan115:f2',
        rawName: 'ABC-123.mkv',
        result: 'identified',
        kind: 'coded',
        code: 'ABC-123',
        title: '某作品',
        actresses: ['某女优'],
        complete: true,
      );
      await log.record(
        providerId: 'pan115',
        itemKey: 'pan115|pan115:f3',
        rawName: 'xuu62.com.mp4',
        result: 'ad',
        reason: '命中广告判定',
      );
      final text = await log.exportText();
      expect(text, contains('总条数：3'));
      expect(text, contains('未识别：1 条'));
      expect(text, contains('判广告：1 条'));
      expect(text, contains('result=unidentified'));
      expect(text, contains('name=某部没番号的片.mkv'));
      expect(text, contains('reason=提不到番号，按片名查不到数据'));
      expect(text, contains('code=ABC-123'));
      expect(text, contains('actresses=某女优'));
    });

    test('条数上限滚动删旧', () async {
      final log = makeLog(maxEntries: 3);
      for (var i = 0; i < 5; i++) {
        await log.record(
          providerId: 'pan115',
          itemKey: 'pan115|pan115:f$i',
          rawName: '片$i.mkv',
          result: 'unidentified',
          reason: '查不到',
        );
      }
      final text = await log.readText();
      final lines = text.split('\n').where((e) => e.isNotEmpty).toList();
      expect(lines.length, 3);
      expect(text, isNot(contains('片0.mkv')));
      expect(text, contains('片4.mkv'));
    });

    test('字段转义：文件名带分隔符/换行仍只占一行', () async {
      final log = makeLog();
      await log.record(
        providerId: 'pan115',
        itemKey: 'pan115|pan115:f1',
        rawName: 'a|b\nc.mkv',
        result: 'unidentified',
        reason: '查不到',
      );
      final lines = (await log.readText())
          .split('\n')
          .where((e) => e.isNotEmpty)
          .toList();
      expect(lines.length, 1);
      expect(lines.single, contains(r'name=a\|b\nc.mkv'));
    });
  });

  group('刮削前台服务桥（12.88）', () {
    test('start/update 节流/stop 转发到通道', () async {
      final calls = <(String, Map<String, dynamic>)>[];
      var now = DateTime(2026, 12, 12, 8);
      final bridge = MethodChannelPanScrapeForegroundBridge(
        invoke: (method, args) async {
          calls.add((method, args));
          return null;
        },
        now: () => now,
      );
      await bridge.start('已刮 0/10');
      await bridge.update('已刮 1/10', 0.1);
      // 2 秒内且进度推进 <2%：节流不发。
      await bridge.update('已刮 1/10', 0.11);
      now = now.add(const Duration(seconds: 3));
      await bridge.update('已刮 2/10', 0.2);
      await bridge.stop(success: true, text: '共刮 10 条');
      expect(calls.map((c) => c.$1), ['start', 'update', 'update', 'stop']);
      expect(calls.last.$2['success'], true);
    });

    test('通道抛错 fail-soft 不冒泡', () async {
      final bridge = MethodChannelPanScrapeForegroundBridge(
        invoke: (method, args) async => throw StateError('no channel'),
      );
      await bridge.start('x');
      await bridge.update('x', 0.5);
      await bridge.stop(success: false, text: 'x');
    });
  });
}
