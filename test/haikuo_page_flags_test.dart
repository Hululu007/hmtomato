import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_site_client.dart';

/// 指南 3.14：URL `#旗标#` 必须按官方 `UrlDetector.clearTag` 的同名表剥离，
/// 并且**不许**把地址自己的锚点、规则自造的片段、续签材料一起吃进去。
void main() {
  test('官方表里的旗标逐个剥掉', () {
    const flags = [
      'isVideo=true',
      'ignoreVideo=true',
      'noHistory',
      'noRecordHistory',
      'noLoading',
      'noRefresh',
      'immersiveTheme',
      'fullTheme',
      'readTheme',
      'gameTheme',
      'autoPage',
      'autoReader',
      'memoryPage',
      'fastPlayMode',
      'checkMetadata=false',
      'originalSize',
      'pre',
      'noPre',
      'background',
      'autoCache',
      'cacheOnly',
      'ignoreImg=true',
      'isMusic=true',
      'ignoreMusic=true',
    ];
    for (final flag in flags) {
      final split = haikuoSplitPageFlags('https://a.test/page#$flag#');
      expect(split.url, 'https://a.test/page', reason: flag);
      expect(split.flags, {flag}, reason: flag);
    }
  });

  test('threads=数字 按名剥，值记进 flags', () {
    final split = haikuoSplitPageFlags('https://a.test/list#threads=8#');
    expect(split.url, 'https://a.test/list');
    expect(split.flags, contains('threads=8'));
  });

  test('多个旗标一起剥，正文字段干净', () {
    final split = haikuoSplitPageFlags(
      'https://a.test/v/1#noHistory#isVideo=true#threads=4#',
    );
    expect(split.url, 'https://a.test/v/1');
    expect(split.flags, {'noHistory', 'isVideo=true', 'threads=4'});
  });

  test('规则自造的旗标保持原样（不吃真片段）', () {
    final split = haikuoSplitPageFlags('https://a.test/x#myOwnFlag#');
    expect(split.url, 'https://a.test/x#myOwnFlag#');
    expect(split.flags, isEmpty);
  });

  test('续签材料 #fqtoken=… 不被剥离', () {
    final raw =
        'https://cdn.test/hls/index.m3u8?token=a#fqtoken=eyJhIjoxfQ';
    final split = haikuoSplitPageFlags(raw);
    expect(split.url, raw);
    expect(split.flags, isEmpty);
  });

  test('地址自身锚点不动', () {
    final split = haikuoSplitPageFlags('https://a.test/doc#section-2');
    expect(split.url, 'https://a.test/doc#section-2');
    expect(split.flags, isEmpty);
  });

  test('没有 # 的地址原样返回', () {
    final split = haikuoSplitPageFlags('https://a.test/x.m3u8');
    expect(split.url, 'https://a.test/x.m3u8');
    expect(split.flags, isEmpty);
  });
}
