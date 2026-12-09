import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/subtitle_online.dart';

void main() {
  group('assrt 搜索解析', () {
    test('标题/版本/格式/语言/下载直链', () {
      const html = '''
<div class="subitem"><div class="sublist_box_title"><span>
<a class="introtitle" target="_blank" title="流浪地球2 (2023)" href="/xml/sub/715/715932.xml">流浪地球2</a>
</span></div><div id="sublist_div"><div id="meta_top">
<span>版本：<b>流浪地球2国配特效字幕.</b></span></div>
<span>格式： Subrip(srt)</span><span>语言：简&nbsp;繁</span>
<a href="#" id="downsubbtn" onclick="javascript:location.href='/download/715932/xx.zip';return false;">下载</a>
</div></div>''';
      final results = parseAssrtSearch(html);
      expect(results, hasLength(1));
      final sub = results.single;
      expect(sub.site, SubtitleSite.assrt);
      expect(sub.id, '715932');
      expect(sub.title, '流浪地球2 (2023)');
      expect(sub.release, contains('国配特效'));
      expect(sub.format, contains('srt'));
      expect(sub.downloadUrl, 'https://assrt.net/download/715932/xx.zip');
    });
  });

  group('subhd 搜索解析', () {
    test('卡片标题/版本/语言/格式', () {
      const html = '''
<div class="float-start f16 fw-bold">
<a class="link-dark align-middle" href='/a/s6NSZ8' target="_blank">流浪地球2</a></div>
<div class="view-text"><a href='/a/s6NSZ8' class='link-dark'>
The.Wandering.Earth.2.2023.1080p.BluRay.x264</a></div>
<div class="text-truncate py-2 f11">
<span class="p-1 fw-bold">简体</span>
<span class="p-1 text-secondary">ASS</span></div>''';
      final results = parseSubhdSearch(html);
      expect(results, hasLength(1));
      final sub = results.single;
      expect(sub.id, 's6NSZ8');
      expect(sub.title, '流浪地球2');
      expect(sub.release, contains('Wandering'));
      expect(sub.lang, '简体');
      expect(sub.format, 'ASS');
    });
  });

  group('zimuku 搜索解析', () {
    test('detail 链接', () {
      const html = '<a href="/detail/12345.html" target="_blank">流浪地球2 简体</a>';
      final results = parseZimukuSearch(html);
      expect(results.single.id, '12345');
      expect(results.single.downloadUrl, 'https://zimuku.org/dld/12345.html');
    });
  });

  group('cue 解析', () {
    test('srt', () {
      final cues = parseSrtCues(
        '1\n00:00:01,000 --> 00:00:03,500\n你好\n世界\n\n'
        '2\n00:00:04,000 --> 00:00:05,000\n<i>第二句</i>\n',
      );
      expect(cues, hasLength(2));
      expect(cues[0].start, const Duration(seconds: 1));
      expect(cues[0].text, '你好\n世界');
      expect(cues[1].text, '第二句');
    });

    test('ass 按 Format 字段序', () {
      final cues = parseAssCues(
        '[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
        'MarginV, Effect, Text\n'
        'Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,'
        '{\\pos(1,2)}你好,世界\\N第二行\n',
      );
      expect(cues, hasLength(1));
      expect(cues.single.text, '你好,世界\n第二行');
      expect(cues.single.end, const Duration(seconds: 3));
    });
  });

  group('解包挑选', () {
    test('zip 里简体优先', () {
      final archive = Archive()
        ..addFile(ArchiveFile.string('movie.cht.srt', '繁'))
        ..addFile(ArchiveFile.string('movie.chs.srt', '简'))
        ..addFile(ArchiveFile.string('readme.txt', 'x'));
      final bytes = ZipEncoder().encode(archive);
      final picked = pickSubtitleFromPack(bytes, 'sub.zip');
      expect(picked.name, 'movie.chs.srt');
    });

    test('rar 明说不能直解', () {
      expect(
        () => pickSubtitleFromPack([0x52, 0x61, 0x72, 0x21], 'a.rar'),
        throwsA(isA<SubtitlePackException>()),
      );
    });

    test('裸 srt 直认', () {
      final picked = pickSubtitleFromPack(utf8.encode('x'), 'a.srt');
      expect(picked.name, 'a.srt');
    });
  });

  group('挂载渲染', () {
    test('textAt 含延迟与开关', () {
      const mounted = MountedSubtitle(
        name: 't',
        cues: [SubtitleCue(Duration(seconds: 1), Duration(seconds: 3), '一句')],
        delayMs: 500,
      );
      expect(mounted.textAt(const Duration(milliseconds: 1200)), '');
      expect(mounted.textAt(const Duration(seconds: 2)), '一句');
      expect(mounted.textAt(const Duration(seconds: 4)), '');
      expect(
        mounted.copyWith(enabled: false).textAt(const Duration(seconds: 2)),
        '',
      );
    });
  });
}
