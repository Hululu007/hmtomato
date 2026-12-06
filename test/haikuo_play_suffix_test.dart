import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

/// 海阔官方播放地址尾部头语法 `地址;{Referer@页面}`（2026-12-07）：
/// 官方 App 能播、壳里播不了的根因之一就是没认这段，把整串当地址。
void main() {
  test('无尾部头：地址原样、头为空', () {
    const url = 'https://c.surrit.com/abc/playlist.m3u8';
    final r = splitHaikuoPlayHeaderSuffix(url);
    expect(r.url, url);
    expect(r.headers, isEmpty);
  });

  test('单对 Referer：剥出地址与头', () {
    final r = splitHaikuoPlayHeaderSuffix(
      'https://c.surrit.com/abc/playlist.m3u8'
      ';{Referer@https://missav.live/cn/idpc-007}',
    );
    expect(r.url, 'https://c.surrit.com/abc/playlist.m3u8');
    expect(r.headers['Referer'], 'https://missav.live/cn/idpc-007');
  });

  test('多对用 && 分隔', () {
    final r = splitHaikuoPlayHeaderSuffix(
      'https://x.test/a.m3u8'
      ';{Referer@https://site.test/p&&User-Agent@Mozilla/5.0 (X11)}',
    );
    expect(r.url, 'https://x.test/a.m3u8');
    expect(r.headers['Referer'], 'https://site.test/p');
    expect(r.headers['User-Agent'], 'Mozilla/5.0 (X11)');
  });

  test('值里的 ；； 还原成 ;', () {
    final r = splitHaikuoPlayHeaderSuffix(
      'https://x.test/a.m3u8;{Cookie@a=1；；b=2}',
    );
    expect(r.headers['Cookie'], 'a=1;b=2');
  });

  test('空花括号解析不出头：原样返回，不误删地址', () {
    const url = 'https://x.test/a.m3u8;{}';
    final r = splitHaikuoPlayHeaderSuffix(url);
    expect(r.url, url);
    expect(r.headers, isEmpty);
  });

  test('地址里本来就有 ;{ 但不带键值对：不吞地址', () {
    const url = 'https://x.test/a.m3u8;{abc}';
    final r = splitHaikuoPlayHeaderSuffix(url);
    expect(r.url, url);
    expect(r.headers, isEmpty);
  });
}
