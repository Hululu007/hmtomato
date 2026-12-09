import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';

import 'package:fqapp/actress/actress_javdb_api.dart';
import 'package:fqapp/actress/actress_onewk_web.dart';
import 'package:fqapp/actress/actress_stills_web_sources.dart';
import 'package:fqapp/services/detail_stills_resolver.dart';
import 'package:fqapp/services/film_detail_fill.dart';

void main() {
  group('剧照来源裁决', () {
    test('站点真剧照优先于 JavDB 与 1wk', () {
      final stills = resolveDetailStills(
        siteStills: ['https://a.example/s1.jpg', 'https://a.example/s2.jpg'],
        javdbStills: ['https://j.example/1.jpg'],
        onewkStills: ['https://w.example/1.jpg'],
      );
      expect(stills, ['https://a.example/s1.jpg', 'https://a.example/s2.jpg']);
    });

    test('站点剧照混入推荐封面整表丢弃，落 JavDB', () {
      final stills = resolveDetailStills(
        siteStills: [
          'https://cdn.example/contents/videos_screenshots/111/cover.jpg',
          'https://cdn.example/contents/videos_screenshots/222/cover.jpg',
          'https://cdn.example/contents/videos_screenshots/333/cover.jpg',
        ],
        javdbStills: ['https://j.example/real1.jpg'],
        otherCovers: [
          'https://cdn.example/contents/videos_screenshots/222/cover.jpg@Referer=https://site.example/',
        ],
      );
      expect(stills, ['https://j.example/real1.jpg']);
    });

    test('JavDB 空落 1wk；全空回空（页面隐藏剧照区）', () {
      expect(
        resolveDetailStills(onewkStills: ['https://w.example/1.jpg']),
        ['https://w.example/1.jpg'],
      );
      expect(resolveDetailStills(), isEmpty);
      expect(
        resolveDetailStills(siteStills: ['https://a.example/cover.jpg'],
            cover: 'https://a.example/cover.jpg'),
        isEmpty,
        reason: '只有封面同图不冒充剧照',
      );
    });

    test('封面同图剔除、去重、上限 24', () {
      final stills = resolveDetailStills(
        javdbStills: [
          'https://j.example/cover.jpg',
          for (var i = 0; i < 30; i++) 'https://j.example/$i.jpg',
          'https://j.example/0.jpg?x=1',
        ],
        cover: 'https://j.example/cover.jpg',
      );
      expect(stills, hasLength(24));
      expect(stills.first, 'https://j.example/0.jpg');
    });

    test('截图 id 分组：封面同 id 组保留，他作 id 剔除', () {
      final stills = resolveDetailStills(
        siteStills: [
          'https://cdn.example/contents/videos_screenshots/111/a.jpg',
          'https://cdn.example/contents/videos_screenshots/111/b.jpg',
          'https://cdn.example/contents/videos_screenshots/222/cover.jpg',
          'https://cdn.example/contents/videos_screenshots/333/cover.jpg',
        ],
        cover:
            'https://cdn.example/contents/videos_screenshots/111/cover.jpg',
      );
      expect(stills, [
        'https://cdn.example/contents/videos_screenshots/111/a.jpg',
        'https://cdn.example/contents/videos_screenshots/111/b.jpg',
      ]);
    });

    test('截图 id 并列最大分不清本片：带 id 全丢落 JavDB', () {
      final stills = resolveDetailStills(
        siteStills: [
          'https://cdn.example/contents/videos_screenshots/111/a.jpg',
          'https://cdn.example/contents/videos_screenshots/222/b.jpg',
        ],
        javdbStills: ['https://j.example/real.jpg'],
      );
      expect(stills, ['https://j.example/real.jpg']);
    });
  });

  group('1wk 剧照解析', () {
    test('正文图收、磁力表与相关推荐之后截断、站务图排除', () {
      final html = '''
        <img src="https://1wk.top/logo.png">
        <img src="https://img.example/cover.jpg">
        <img data-src="https://img.example/still1.jpg">
        <img src="https://img.example/still2.jpg">
        <table id="Magnet-cont"><tr><td>x</td></tr></table>
        <img src="https://img.example/other-cover.jpg">
      ''';
      expect(
        onewkStillsOf(html, cover: 'https://img.example/cover.jpg'),
        ['https://img.example/still1.jpg', 'https://img.example/still2.jpg'],
      );
    });

    test('只有一张图视为封面回空', () {
      expect(
        onewkStillsOf('<img src="https://img.example/cover.jpg">'),
        isEmpty,
      );
    });
  });

  group('番号解析与补全接线', () {
    test('resolveFilmCode 从标题抠番号', () {
      expect(
        resolveFilmCode(id: '', title: 'SSIS-123 三上悠亜'),
        contains('SSIS'),
      );
    });

    test('JavDB 无剧照时 1wk 补位进 onewkStills', () async {
      final fill = await fillFilmDetailByCode(
        code: 'SSIS-123',
        javdbClient: JavdbApiClient(
          fetch: (_) async =>
              jsonEncode({'success': 1, 'data': {'movies': const []}}),
        ),
        dbHandle: (_) async => {'ok': false},
        onewkFetch: (url) async {
          if (url.contains('search.php') && !url.contains('s=')) {
            return '<input name="code" value="123">'
                '<input name="hash" value="abcdef">';
          }
          if (url.contains('search.php')) {
            return '<div class="post grid"><a href="/c/abc">x</a>'
                '<span class="time">SSIS-123</span></div>';
          }
          return '<img src="https://img.example/a.jpg">'
              '<img src="https://img.example/b.jpg">';
        },
      );
      expect(fill.onewkStills, [
        'https://img.example/a.jpg',
        'https://img.example/b.jpg',
      ]);
    });
  });
  group('剧照备用兜底 ltxlib/JavBus', () {
    test('裁决顺序 1wk 空落 ltxlib，ltxlib 空落 JavBus', () {
      expect(
        resolveDetailStills(
          ltxlibStills: ['https://l.example/1.jpg'],
          javbusStills: ['https://b.example/1.jpg'],
        ),
        ['https://l.example/1.jpg'],
      );
      expect(
        resolveDetailStills(javbusStills: ['https://b.example/1.jpg']),
        ['https://b.example/1.jpg'],
      );
    });

    test('ltxlib 解析截断推荐区、剔封面与站务图、单张回空', () {
      const html = '<img src="https://l.example/cover.jpg">'
          '<img src="https://l.example/logo.png">'
          '<img src="https://l.example/s1.jpg">'
          '<img data-src="https://l.example/s2.jpg">'
          '相关推荐<img src="https://l.example/other.jpg">';
      expect(
        ltxlibStillsOf(html, cover: 'https://l.example/cover.jpg'),
        ['https://l.example/s1.jpg', 'https://l.example/s2.jpg'],
      );
      expect(
        ltxlibStillsOf('<img src="https://l.example/only.jpg">'),
        isEmpty,
      );
    });

    test('JavBus 样图区大图优先', () {
      const html = '<div id="sample-waterfall">'
          '<a class="sample-box" href="https://b.example/big1.jpg">'
          '<img src="https://b.example/thumb1.jpg"></a>'
          '<a class="sample-box" href="https://b.example/big2.jpg">'
          '<img src="https://b.example/thumb2.jpg"></a></div>';
      expect(javbusStillsOf(html), [
        'https://b.example/big1.jpg',
        'https://b.example/big2.jpg',
      ]);
    });
  });

}
