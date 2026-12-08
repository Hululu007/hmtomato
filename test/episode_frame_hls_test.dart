import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/episode_frame_hls.dart';

/// m3u8 解析（纯函数）：多码率选路、AES-128 密钥、fMP4 init 段、分片字节区间。
void main() {
  final base = Uri.parse('https://cdn.example.com/show/index.m3u8');

  test('主清单挑码率最低且带分辨率的一路', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1920x1080
hd/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=400000
sd/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720
mid/index.m3u8
''';
    final playlist = EpisodeHlsSample.parsePlaylistForTest(master, base);
    expect(playlist.isMaster, isTrue);
    expect(playlist.segments, isEmpty);
    // 只在带 RESOLUTION 的候选里挑最低码率（纯音频/无尺寸那路不要）。
    expect(
      playlist.variants.single.toString(),
      'https://cdn.example.com/show/mid/index.m3u8',
    );
  });

  test('子清单的地址按主清单自身解析，不会被当成分片', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900000
v1/prog.m3u8
''';
    final playlist = EpisodeHlsSample.parsePlaylistForTest(master, base);
    expect(playlist.segments, isEmpty);
    expect(playlist.variants, hasLength(1));
    expect(playlist.variants.single.path, '/show/v1/prog.m3u8');
  });

  test('AES-128 密钥与 IV 解析', () {
    const media = '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:7
#EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x0000000000000000000000000000000a
#EXTINF:6.0,
seg0.ts
#EXTINF:6.0,
seg1.ts
''';
    final playlist = EpisodeHlsSample.parsePlaylistForTest(media, base);
    expect(playlist.mediaSequence, 7);
    expect(playlist.segments, hasLength(2));
    final key = playlist.segments.first.key;
    expect(key, isNotNull);
    expect(key!.isAes128, isTrue);
    expect(key.uri.toString(), 'https://cdn.example.com/show/key.bin');
    expect(key.iv, Uint8List.fromList(<int>[...List<int>.filled(15, 0), 0x0a]));
    // 序列号从 MEDIA-SEQUENCE 起算，默认 IV 才不会错位。
    expect(playlist.segments.map((row) => row.sequence), <int>[7, 8]);
  });

  test('METHOD=NONE 之后的分片不带密钥', () {
    const media = '''
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="k.bin"
#EXTINF:6.0,
a.ts
#EXT-X-KEY:METHOD=NONE
#EXTINF:6.0,
b.ts
''';
    final playlist = EpisodeHlsSample.parsePlaylistForTest(media, base);
    expect(playlist.segments[0].key, isNotNull);
    expect(playlist.segments[1].key, isNull);
  });

  test('fMP4 的 EXT-X-MAP 带字节区间', () {
    const media = '''
#EXTM3U
#EXT-X-MAP:URI="init.mp4",BYTERANGE="720@0"
#EXTINF:4.0,
#EXT-X-BYTERANGE:1200@720
seg1.m4s
#EXTINF:4.0,
#EXT-X-BYTERANGE:900
seg2.m4s
''';
    final playlist = EpisodeHlsSample.parsePlaylistForTest(media, base);
    expect(playlist.mapUri.toString(), 'https://cdn.example.com/show/init.mp4');
    expect(playlist.mapRangeStart, 0);
    expect(playlist.mapRangeLength, 720);
    expect(playlist.segments[0].rangeStart, 720);
    expect(playlist.segments[0].rangeLength, 1200);
    // 省略 @ 起始时接着上一段的末尾算。
    expect(playlist.segments[1].rangeStart, 1920);
    expect(playlist.segments[1].rangeLength, 900);
  });

  test('AES 解密按 16 字节分组解，尾块不足一个分组就丢掉', () {
    final key = Uint8List.fromList(List<int>.generate(16, (index) => index));
    final iv = Uint8List(16);
    final plain = Uint8List.fromList(List<int>.generate(32, (index) => 0x5A));
    // 正好两个分组：整段解。
    expect(
      EpisodeHlsSample.aes128CbcDecryptForTest(key, iv, plain),
      hasLength(32),
    );
    // 多出半个分组：只解整分组，尾巴丢掉，绝不把残块当明文交出去。
    expect(
      EpisodeHlsSample.aes128CbcDecryptForTest(
        key,
        iv,
        Uint8List.fromList([...plain, 0x00]),
      ),
      hasLength(32),
    );
    // 不足一个分组：空。
    expect(
      EpisodeHlsSample.aes128CbcDecryptForTest(
        key,
        iv,
        Uint8List.fromList(List<int>.filled(15, 1)),
      ),
      Uint8List(0),
    );
  });
}
