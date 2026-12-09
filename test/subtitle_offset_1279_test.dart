// 字幕偏移按站记忆+换集恢复快照、编码探测补齐（12.79 批1）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/subtitle_online.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<int> utf16Bytes(String text, {required bool le, bool bom = false}) {
  final out = <int>[
    if (bom) ...(le ? [0xFF, 0xFE] : [0xFE, 0xFF]),
  ];
  for (final unit in text.codeUnits) {
    if (le) {
      out.addAll([unit & 0xFF, unit >> 8]);
    } else {
      out.addAll([unit >> 8, unit & 0xFF]);
    }
  }
  return out;
}

MountedSubtitle mountedSample({
  int delayMs = 0,
  String sourceId = 'online:assrt:123',
  String cacheFile = 'assrt_123_a.srt',
  String localPath = '',
}) => MountedSubtitle(
  name: '样本字幕',
  cues: const [SubtitleCue(Duration.zero, Duration(seconds: 2), '你好')],
  delayMs: delayMs,
  sourceId: sourceId,
  cacheFile: cacheFile,
  localPath: localPath,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('编码探测', () {
    const srt = '1\n00:00:01,000 --> 00:00:02,000\n中文 字幕\n';

    test('UTF-8 无 BOM / 带 BOM', () {
      expect(decodeSubtitleBytes(utf8.encode(srt)), srt);
      expect(decodeSubtitleBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(srt)]), srt);
    });

    test('UTF-16LE/BE 带 BOM（含代理对）', () {
      const text = '中文😀字幕';
      expect(decodeSubtitleBytes(utf16Bytes(text, le: true, bom: true)), text);
      expect(decodeSubtitleBytes(utf16Bytes(text, le: false, bom: true)), text);
    });

    test('UTF-16LE/BE 无 BOM 靠零字节嗅探，不被 UTF-8 严格吞', () {
      expect(decodeSubtitleBytes(utf16Bytes(srt, le: true)), srt);
      expect(decodeSubtitleBytes(utf16Bytes(srt, le: false)), srt);
    });

    test('GBK/GB18030 双字节中文走 GBK 表', () {
      // 中=D6D0 文=CEC4 字=D7D6 幕=C4BB
      final bytes = <int>[
        ...ascii.encode('1\n00:00:01,000 --> 00:00:02,000\n'),
        0xD6,
        0xD0,
        0xCE,
        0xC4,
        0x20,
        0xD7,
        0xD6,
        0xC4,
        0xBB,
        0x0A,
      ];
      final text = decodeSubtitleBytes(bytes);
      expect(text, contains('中文 字幕'));
      expect(parseSrtCues(text).single.text, '中文 字幕');
    });

    test('GB18030 四字节生僻字降级单替换符，不漏 ASCII 垃圾', () {
      // 四字节序列 81 30 81 30 夹在中文之间。
      final bytes = <int>[0xD6, 0xD0, 0x81, 0x30, 0x81, 0x30, 0xCE, 0xC4];
      expect(decodeSubtitleBytes(bytes), '中\uFFFD文');
    });

    test('latin1 西文不被误判 GBK', () {
      // café résumé：é=E9，后随空格/字母/结尾，高字节不成对或成对不足。
      final bytes = <int>[
        ...ascii.encode('caf'),
        0xE9,
        ...ascii.encode(' r'),
        0xE9,
        ...ascii.encode('sum'),
        0xE9,
      ];
      expect(decodeSubtitleBytes(bytes), 'café résumé');
    });

    test('纯 ASCII 与空字节', () {
      expect(decodeSubtitleBytes(ascii.encode('hello')), 'hello');
      expect(decodeSubtitleBytes(const []), '');
    });
  });

  group('站点快照编解码', () {
    test('encode/decode 往返、坏数据回空', () {
      final map = {
        'site-a': const SubtitleSiteSnapshot(
          delayMs: 1500,
          fontScale: 1.2,
          enabled: false,
          sourceId: 'online:cat:/subs/1/x.srt',
          sourceName: 'ABC-123 简体',
          cacheFile: 'cat__subs_1_x.srt_x.srt',
          keyword: 'ABC-123',
          updatedAtMs: 42,
        ),
      };
      final back = SubtitleSiteMemory.decodeMap(
        SubtitleSiteMemory.encodeMap(map),
      );
      expect(back['site-a']!.delayMs, 1500);
      expect(back['site-a']!.enabled, isFalse);
      expect(back['site-a']!.sourceId, 'online:cat:/subs/1/x.srt');
      expect(back['site-a']!.keyword, 'ABC-123');
      expect(SubtitleSiteMemory.decodeMap('not json'), isEmpty);
      expect(SubtitleSiteMemory.decodeMap(null), isEmpty);
    });

    test('prune 封顶淘汰最旧', () {
      final map = {
        for (var i = 0; i < SubtitleSiteMemory.maxSites + 5; i++)
          's$i': SubtitleSiteSnapshot(updatedAtMs: i),
      };
      final pruned = SubtitleSiteMemory.prune(map);
      expect(pruned, hasLength(SubtitleSiteMemory.maxSites));
      expect(pruned.containsKey('s0'), isFalse);
      expect(pruned.containsKey('s${SubtitleSiteMemory.maxSites + 4}'), isTrue);
    });

    test('applyTo 只套偏移/开关/字号，源标识不动', () {
      const snap = SubtitleSiteSnapshot(
        delayMs: -500,
        fontScale: 1.3,
        enabled: false,
      );
      final applied = snap.applyTo(mountedSample(delayMs: 999));
      expect(applied.delayMs, -500);
      expect(applied.fontScale, 1.3);
      expect(applied.enabled, isFalse);
      expect(applied.sourceId, 'online:assrt:123');
      expect(applied.cacheFile, 'assrt_123_a.srt');
    });
  });

  group('按站记忆与恢复', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SubtitleSiteMemory.resetForTest();
      AutoSubtitle.resetForTest();
      mountedSubtitle.value = null;
    });

    test('偏移按站隔离持久化，重读仍在', () async {
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: 1500),
        siteKey: 'missav',
        keyword: 'ABC-123',
      );
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: -1000),
        siteKey: 'jable',
        keyword: 'XYZ-9',
      );
      expect((await SubtitleSiteMemory.snapshotFor('missav'))!.delayMs, 1500);
      expect((await SubtitleSiteMemory.snapshotFor('jable'))!.delayMs, -1000);
      // 模拟重启：清内存缓存，从 prefs 重读。
      SubtitleSiteMemory.resetForTest();
      final snap = await SubtitleSiteMemory.snapshotFor('missav');
      expect(snap!.delayMs, 1500);
      expect(snap.sourceId, 'online:assrt:123');
      expect(snap.cacheFile, 'assrt_123_a.srt');
    });

    test('无站点 key 不记（详情预取）', () async {
      await SubtitleSiteMemory.recordMounted(mountedSample(delayMs: 500));
      expect(await SubtitleSiteMemory.snapshotFor('platform'), isNull);
    });

    test('进集恢复：已挂字幕套该站偏移', () async {
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: 2000),
        siteKey: 'missav',
        keyword: 'ABC-123',
      );
      mountedSubtitle.value = mountedSample(delayMs: 0);
      final ok = await SubtitleSiteMemory.restoreForSite(
        'missav',
        keyword: 'ABC-123',
      );
      expect(ok, isTrue);
      expect(mountedSubtitle.value!.delayMs, 2000);
      expect(SubtitleSiteMemory.currentSiteKey, 'missav');
    });

    test('换集恢复：无挂载同片按缓存文件重挂选中源+偏移', () async {
      final dir = await Directory.systemTemp.createTemp('sub_snap_');
      addTearDown(() => dir.delete(recursive: true));
      await File(
        '${dir.path}/assrt_123_a.srt',
      ).writeAsString('1\n00:00:01,000 --> 00:00:02,000\n重挂成功\n');
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: 1500),
        siteKey: 'missav',
        keyword: 'ABC-123',
      );
      mountedSubtitle.value = null;
      final ok = await SubtitleSiteMemory.restoreForSite(
        'missav',
        keyword: 'ABC-123',
        cacheDirPath: dir.path,
      );
      expect(ok, isTrue);
      expect(mountedSubtitle.value!.delayMs, 1500);
      expect(mountedSubtitle.value!.sourceId, 'online:assrt:123');
      expect(
        mountedSubtitle.value!.textAt(const Duration(milliseconds: 2600)),
        '重挂成功',
      );
    });

    test('异片不重挂旧文件，只等新挂套偏移', () async {
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: 1500),
        siteKey: 'missav',
        keyword: 'ABC-123',
      );
      mountedSubtitle.value = null;
      final ok = await SubtitleSiteMemory.restoreForSite(
        'missav',
        keyword: 'OTHER-1',
      );
      expect(ok, isFalse);
      expect(mountedSubtitle.value, isNull);
    });

    test('本地字幕快照按路径重挂', () async {
      final dir = await Directory.systemTemp.createTemp('sub_local_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/local.srt';
      await File(
        path,
      ).writeAsString('1\n00:00:00,500 --> 00:00:01,500\n本地恢复\n');
      await SubtitleSiteMemory.recordMounted(
        mountedSample(
          delayMs: -500,
          sourceId: 'local:local.srt',
          cacheFile: '',
          localPath: path,
        ),
        siteKey: 'platform',
        keyword: '某片',
      );
      mountedSubtitle.value = null;
      final ok = await SubtitleSiteMemory.restoreForSite(
        'platform',
        keyword: '某片',
      );
      expect(ok, isTrue);
      expect(mountedSubtitle.value!.delayMs, -500);
      expect(mountedSubtitle.value!.cues.single.text, '本地恢复');
    });

    test('卸载清源保偏移，换集不再重挂', () async {
      await SubtitleSiteMemory.recordMounted(
        mountedSample(delayMs: 1500),
        siteKey: 'missav',
        keyword: 'ABC-123',
      );
      await SubtitleSiteMemory.clearSource(siteKey: 'missav');
      final snap = await SubtitleSiteMemory.snapshotFor('missav');
      expect(snap!.delayMs, 1500);
      expect(snap.hasSource, isFalse);
      mountedSubtitle.value = null;
      expect(
        await SubtitleSiteMemory.restoreForSite('missav', keyword: 'ABC-123'),
        isFalse,
      );
      expect(mountedSubtitle.value, isNull);
    });
  });
}
