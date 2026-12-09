// Momomo79 批8 G1/G2/G3 单测：MPV 内核面接在线字幕、MDK 内核
// 面接在线字幕、演员库随 KernelPlayerPage 内核分流覆盖。
//
// 覆盖：缓存文件名拼法与挂载凭据字段、MPV file:// 外挂构造、
// MDK cue 直转（含 delay 折算）、源码契约（两页监听
// mountedSubtitle、KernelPlayerPage 直建两页无另立接线）。
// 不碰网络与播放器实例；文件存在判定用系统临时目录真文件。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/mdk_subtitle_overlay.dart';
import 'package:fqapp/services/mounted_subtitle_kernel.dart';
import 'package:fqapp/services/subtitle_online.dart';

const _cues = <SubtitleCue>[
  SubtitleCue(Duration(seconds: 1), Duration(seconds: 3), '第一句'),
  SubtitleCue(Duration(seconds: 5), Duration(seconds: 7), '第二句'),
];

String _readLib(String relative) =>
    File('lib/$relative').readAsStringSync();

void main() {
  group('挂载凭据（G1 前置）', () {
    test('cacheFileNameFor 与落缓存同拼法，非法字符转下划线', () {
      const sub = OnlineSubtitle(
        site: SubtitleSite.assrt,
        id: '715932',
        title: '流浪地球2',
      );
      expect(
        cacheFileNameFor(sub, '流浪地球2.chs.srt'),
        'assrt_715932_____2.chs.srt',
      );
      expect(
        cacheFileNameFor(sub, 'a.srt'),
        'assrt_715932_a.srt',
      );
    });

    test('MountedSubtitle 带 cacheFile/sourceId/localPath，copyWith 不丢', () {
      const mounted = MountedSubtitle(
        name: '在线字幕',
        cues: _cues,
        sourceId: 'online:assrt:715932',
        cacheFile: 'assrt_715932_a.srt',
      );
      expect(mounted.cacheFile, 'assrt_715932_a.srt');
      final changed = mounted.copyWith(delayMs: 500);
      expect(changed.cacheFile, 'assrt_715932_a.srt');
      expect(changed.sourceId, 'online:assrt:715932');
      expect(changed.delayMs, 500);
    });

    test('mountedSubtitleFilePath：缓存优先，本地导入走 localPath', () {
      const cached = MountedSubtitle(
        name: '在线',
        cues: _cues,
        cacheFile: 'cat_1_x.srt',
      );
      expect(
        mountedSubtitleFilePath(cached, '/support'),
        '/support/online_subtitles/cat_1_x.srt',
      );
      const local = MountedSubtitle(
        name: '本地',
        cues: _cues,
        localPath: '/sdcard/sub.srt',
      );
      expect(mountedSubtitleFilePath(local, '/support'), '/sdcard/sub.srt');
      const bare = MountedSubtitle(name: '裸', cues: _cues);
      expect(mountedSubtitleFilePath(bare, '/support'), isNull);
    });
  });

  group('MPV 面（G1）', () {
    test('subtitleFormatForFileName：ass/srt/vtt 认，白名单外空串', () {
      expect(subtitleFormatForFileName('a.ass'), 'ass');
      expect(subtitleFormatForFileName('a.SRT'), 'srt');
      expect(subtitleFormatForFileName('a.vtt'), 'vtt');
      expect(subtitleFormatForFileName('a.txt'), '');
      expect(subtitleFormatForFileName('noext'), '');
    });

    test('缓存 srt/ass 挂成 file:// 外挂，label 取挂载名', () {
      final dir = Directory.systemTemp.createTempSync('mpv_sub_');
      try {
        final srt = File('${dir.path}/x.srt')
          ..writeAsStringSync('1\n00:00:01,000 --> 00:00:03,000\n你好\n');
        final ass = File('${dir.path}/y.ass')
          ..writeAsStringSync('[Events]\nFormat: Start, End, Text\n');
        const mounted = MountedSubtitle(
          name: '流浪地球2 · 射手网',
          cues: _cues,
          cacheFile: 'assrt_715932_x.srt',
        );
        final fromSrt = externalSubtitleForMountedFile(mounted, srt.path);
        expect(fromSrt, isNotNull);
        expect(fromSrt!.url, Uri.file(srt.path).toString());
        expect(fromSrt.url, startsWith('file://'));
        expect(fromSrt.format, 'srt');
        expect(fromSrt.label, '流浪地球2 · 射手网');
        final fromAss = externalSubtitleForMountedFile(mounted, ass.path);
        expect(fromAss!.format, 'ass');
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('本地导入 localPath 同样挂成 file:// 外挂', () {
      final dir = Directory.systemTemp.createTempSync('mpv_local_');
      try {
        final file = File('${dir.path}/local.srt')
          ..writeAsStringSync('1\n00:00:01,000 --> 00:00:03,000\n你好\n');
        final mounted = MountedSubtitle(
          name: 'local.srt',
          cues: _cues,
          localPath: file.path,
        );
        final ext = externalSubtitleForMountedFile(
          mounted,
          mountedSubtitleFilePath(mounted, '/support'),
        );
        expect(ext, isNotNull);
        expect(ext!.url, Uri.file(file.path).toString());
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('无挂载／关掉／无 cue／文件不存在／无凭据回 null（回落默认轨）', () {
      const mounted = MountedSubtitle(name: '在线', cues: _cues);
      expect(externalSubtitleForMountedFile(null, '/x/a.srt'), isNull);
      expect(
        externalSubtitleForMountedFile(
          mounted.copyWith(enabled: false),
          '/x/a.srt',
        ),
        isNull,
      );
      expect(
        externalSubtitleForMountedFile(
          const MountedSubtitle(name: '空', cues: []),
          '/x/a.srt',
        ),
        isNull,
      );
      expect(
        externalSubtitleForMountedFile(mounted, '/x/not_exist.srt'),
        isNull,
      );
      expect(externalSubtitleForMountedFile(mounted, null), isNull);
    });
  });

  group('MDK 面（G2）', () {
    test('cue 直转：文本/起止原样，delay 正向后移', () {
      const mounted = MountedSubtitle(
        name: '在线',
        cues: _cues,
        delayMs: 1500,
      );
      final cues = mountedSubtitleOverlayCues(mounted);
      expect(cues, hasLength(2));
      expect(cues[0].start, const Duration(milliseconds: 2500));
      expect(cues[0].end, const Duration(milliseconds: 4500));
      expect(cues[0].text, '第一句');
      expect(cues[1].start, const Duration(milliseconds: 6500));
    });

    test('delay 负向：跨 0 的起压到 0，整条过去的丢弃', () {
      const mounted = MountedSubtitle(
        name: '在线',
        cues: _cues,
        delayMs: -2500,
      );
      final cues = mountedSubtitleOverlayCues(mounted);
      // 第一条 1–3s 移后 −1.5–0.5s：未整条过去，起压到 0 保留；
      // 第二条 5–7s 移后 2.5–4.5s。
      expect(cues, hasLength(2));
      expect(cues[0].start, Duration.zero);
      expect(cues[0].end, const Duration(milliseconds: 500));
      expect(cues[0].text, '第一句');
      expect(cues[1].start, const Duration(milliseconds: 2500));
      expect(cues[1].end, const Duration(milliseconds: 4500));
      expect(cues[1].text, '第二句');
      // 整条被压到过去的才丢弃：delay −8s 时两条 end 皆 ≤0。
      const past = MountedSubtitle(
        name: '在线',
        cues: _cues,
        delayMs: -8000,
      );
      expect(mountedSubtitleOverlayCues(past), isEmpty);
    });

    test('无挂载／关掉／无 cue 回空（页内清叠加）', () {
      expect(mountedSubtitleOverlayCues(null), isEmpty);
      expect(
        mountedSubtitleOverlayCues(
          const MountedSubtitle(name: '关', cues: _cues, enabled: false),
        ),
        isEmpty,
      );
      expect(
        mountedSubtitleOverlayCues(
          const MountedSubtitle(name: '空', cues: []),
        ),
        isEmpty,
      );
    });

    test('转出的 cue 能被现有 subtitleCueAt 按位命中', () {
      const mounted = MountedSubtitle(
        name: '在线',
        cues: _cues,
        delayMs: 1000,
      );
      final cues = mountedSubtitleOverlayCues(mounted);
      // 折算后第一句 2s–4s：2.5s 命中，1.5s 未到。
      expect(
        subtitleCueAt(cues, const Duration(milliseconds: 2500))?.text,
        '第一句',
      );
      expect(
        subtitleCueAt(cues, const Duration(milliseconds: 1500)),
        isNull,
      );
    });
  });

  group('源码契约', () {
    test('MPV 页监听 mountedSubtitle，走缓存文件外挂，卸载恢复默认', () {
      final src = _readLib('pages/mpv_player_page.dart');
      expect(src, contains('mountedSubtitle.addListener('));
      expect(src, contains('mountedSubtitle.removeListener('));
      expect(src, contains('mpvExternalSubtitleForMounted'));
      expect(src, contains('_restoreDefaultSubtitle'));
      expect(src, contains('_onlineSubApplied'));
    });

    test('MDK 页监听 mountedSubtitle，直转 cue 填叠加，卸载清叠加', () {
      final src = _readLib('pages/mdk_player_page.dart');
      expect(src, contains('mountedSubtitle.addListener('));
      expect(src, contains('mountedSubtitle.removeListener('));
      expect(src, contains('mountedSubtitleOverlayCues'));
      expect(src, contains('_applyMountedSubtitleToOverlay'));
      expect(src, contains('_onlineSubApplied'));
    });

    test('G3：KernelPlayerPage 按内核直建两页，不另立字幕接线', () {
      final src = _readLib('pages/kernel_player_page.dart');
      expect(src, contains('MpvPlayerPage('));
      expect(src, contains('MdkPlayerPage('));
      expect(src, isNot(contains('mountedSubtitle')));
    });

    test('G3：演员库播放经 KernelPlayerPage 分流', () {
      final src = _readLib('actress/actress_adapter_player.dart');
      expect(src, contains('KernelPlayerPage('));
    });
  });
}
