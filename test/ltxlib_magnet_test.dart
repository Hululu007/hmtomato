import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_magnet_web_sources.dart';

import 'dart:convert';

void main() {
  const hash = '0123456789abcdef0123456789abcdef01234567';
  test('明文+转义磁力提取去重', () {
    final body =
        '<a href="magnet:?xt=urn:btih:$hash&amp;dn=IPX-811">x</a>'
        r'{"m":"magnet:?xt=urn:btih:'
        '$hash'
        r'\u0026dn=dup"}';
    final links = ltxlibMagnetsOf(body, code: 'IPX-811');
    expect(links.length, 1);
    expect(links.first.name, 'IPX-811');
  });
  test('base64 藏磁力提取', () {
    final magnet = 'magnet:?xt=urn:btih:$hash&dn=IPX-811-HD';
    final body = '<a id="${base64Encode(utf8.encode(magnet))}">y</a>';
    final links = ltxlibMagnetsOf(body);
    expect(links.length, 1);
    expect(links.first.url, magnet);
  });
  test('直达详情取磁力', () async {
    final links = await ltxlibMagnetsForCode((url) async {
      expect(url, contains('/movie/IPX-811'));
      return 'magnet:?xt=urn:btih:$hash&dn=IPX-811';
    }, 'ipx-811');
    expect(links.length, 1);
  });
  test('名单含 ltxlib 且优先', () {
    expect(magnetWebSources.first.id, 'ltxlib');
  });
}
