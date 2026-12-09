import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_javlibrary_web.dart';

const detailHtml = '''
<div id="video_title"><h3 class="post-title text"><a href="./?v=javliabc">IPX-811 标题片名</a></h3></div>
<div id="video_jacket"><img id="video_jacket_img" src="//pics.javlibrary.example/cover.jpg"></div>
<div id="video_info">
<div id="video_id" class="item"><table><tr><td class="header">识别码:</td><td class="text">IPX-811</td></tr></table></div>
<div id="video_date" class="item"><table><tr><td class="header">发行日期:</td><td class="text">2023-05-09</td></tr></table></div>
<div id="video_length" class="item"><table><tr><td class="header">长度:</td><td class="text">120 分钟</td></tr></table></div>
<div id="video_director" class="item"><span class="text"><a href="vl_director.php">导演甲</a></span></div>
<div id="video_maker" class="item"><span class="text"><a href="vl_maker.php">IDEA POCKET</a></span></div>
<div id="video_label" class="item"><span class="text"><a href="vl_label.php">IPX</a></span></div>
<div id="video_series" class="item"><span class="text"><a href="vl_series.php">系列名</a></span></div>
<div id="video_genres" class="item"><span class="genre"><a href="vl_genre.php">巨乳</a></span><span class="genre"><a href="vl_genre.php">单体作品</a></span></div>
<div id="video_cast" class="item"><span class="cast"><span class="star"><a href="vl_star.php">女优甲</a></span></span><span class="cast"><span class="star"><a href="vl_star.php">女优乙</a></span></span></div>
<div id="video_review" class="item"><span class="score">(8.42)</span></div>
</div>
<div class="previewthumbs"><img src="https://pics.javlibrary.example/s1.jpg"><img src="https://pics.javlibrary.example/cover.jpg"><img src="//pics.javlibrary.example/s2.jpg"></div>
''';

void main() {
  test('详情解析全字段', () {
    final info = javlibraryDetailOf(detailHtml, code: 'IPX-811');
    expect(info.code, 'IPX-811');
    expect(info.title, '标题片名');
    expect(info.cover, 'https://pics.javlibrary.example/cover.jpg');
    expect(info.releaseDate, '2023-05-09');
    expect(info.durationText, '120 分钟');
    expect(info.director, '导演甲');
    expect(info.maker, 'IDEA POCKET');
    expect(info.series, '系列名');
    expect(info.score, '8.42');
    expect(info.cast, ['女优甲', '女优乙']);
    expect(info.genres, ['巨乳', '单体作品']);
    expect(info.stills.length, 2);
  });

  test('番号对不上回空不冒充', () {
    expect(javlibraryDetailOf(detailHtml, code: 'SSIS-001').isEmpty, isTrue);
  });

  test('挑战页识别回空', () {
    const html = '<title>Just a moment...</title>cf_chl';
    expect(javlibraryChallengePage(html), isTrue);
    expect(javlibraryDetailOf(html, code: 'IPX-811').isEmpty, isTrue);
  });

  test('搜索列表认亲', () {
    const html = '''
<div class="video" id="vid_javli1"><a href="./?v=javli1"><div class="id">SSIS-001</div></a></div>
<div class="video" id="vid_javli2"><a href="./?v=javli2"><div class="id">IPX-811</div></a></div>
''';
    expect(javlibraryDetailPathOf(html, 'IPX-811'), './?v=javli2');
    expect(javlibraryDetailPathOf(html, 'ABC-123'), isNull);
  });

  test('全程：列表认亲后拉详情，挑战镜像跳过', () async {
    var calls = 0;
    Future<String> fetch(String url) async {
      calls++;
      if (url.contains('g7k')) return 'Just a moment cf_chl';
      if (url.contains('vl_searchbyid')) {
        return '<div class="video"><a href="./?v=javli2">'
            '<div class="id">IPX-811</div></a></div>';
      }
      return detailHtml;
    }

    final info = await javlibraryInfoForCode(fetch, 'IPX-811');
    expect(info.maker, 'IDEA POCKET');
    expect(calls, 2);
  });
}
