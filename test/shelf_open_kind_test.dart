import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/pages/library_page.dart';
import 'package:fqapp/services/nonvideo_play.dart';

/// 2026-12-08 用户令：「书架其他分类 小说 漫画 听书，添加进书架要能打开播放
/// 和阅读」。
///
/// 病根是打开形态只按站方第一条集数的地址形态猜：站点把正文 / 图集藏在一层
/// HTML 页后面时，判出来是 video → 拿视频内核去播一个网页 → 打不开。现在
/// 由书架分区说话（小说 tab → 阅读器、漫画 tab → 看图、听书 tab → 听书
/// 播放器），站方明确回的是真实视频流时才让视频说了算。
void main() {
  group('书架分区 → 打开形态', () {
    test('小说 / 漫画 / 听书 / 音乐各有对应形态，影视交给站方判定', () {
      expect(shelfOpenKindOf(ShelfSection.novel), PlayUrlKind.novel);
      expect(shelfOpenKindOf(ShelfSection.comic), PlayUrlKind.pics);
      expect(shelfOpenKindOf(ShelfSection.audio), PlayUrlKind.audio);
      expect(shelfOpenKindOf(ShelfSection.music), PlayUrlKind.audio);
      expect(shelfOpenKindOf(ShelfSection.film), isNull);
    });
  });

  group('声明形态 vs 站方形态谁说话算数', () {
    test('站点把正文藏在 HTML 页后面 → 按书架分区走进阅读器', () {
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.novel,
          detected: PlayUrlKind.video,
          firstUrl: 'https://book.example.com/chapter/12.html',
        ),
        PlayUrlKind.novel,
      );
    });

    test('漫画站回的是章节页 → 按书架分区走进看图', () {
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.pics,
          detected: PlayUrlKind.video,
          firstUrl: 'https://comic.example.com/ch/12',
        ),
        PlayUrlKind.pics,
      );
    });

    test('听书站回无扩展名接口串 → 按书架分区走进听书播放器', () {
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.audio,
          detected: PlayUrlKind.video,
          firstUrl: 'https://audio.example.com/api/stream?id=9',
        ),
        PlayUrlKind.audio,
      );
    });

    test('阅读 tab 里混进的真是视频流 → 仍按视频走，不能塞进阅读器', () {
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.pics,
          detected: PlayUrlKind.video,
          firstUrl: 'https://cdn.example.com/hls/index.m3u8?token=1',
        ),
        PlayUrlKind.video,
      );
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.novel,
          detected: PlayUrlKind.video,
          firstUrl: 'https://cdn.example.com/a/b.mp4',
        ),
        PlayUrlKind.video,
      );
    });

    test('影视分区（无声明）与形态一致时都用站方判定', () {
      expect(
        resolveShelfOpenKind(
          preferred: null,
          detected: PlayUrlKind.video,
          firstUrl: 'https://cdn.example.com/a.m3u8',
        ),
        PlayUrlKind.video,
      );
      expect(
        resolveShelfOpenKind(
          preferred: PlayUrlKind.novel,
          detected: PlayUrlKind.novel,
          firstUrl: 'novel://x',
        ),
        PlayUrlKind.novel,
      );
    });
  });

  group('小说正文容错解析', () {
    test('novel:// 载荷解出正文', () {
      expect(
        novelTextOfPlayUrl('novel://{"title":"第1章","content":"正文在这里"}'),
        '正文在这里',
      );
    });

    test('裸文本剥标签当正文', () {
      expect(
        novelTextOfPlayUrl('第一段<br>第二段&nbsp;结束'),
        '第一段\n第二段 结束',
      );
    });

    test('裸章节页地址不当正文，回空串也不抛异常', () {
      expect(novelTextOfPlayUrl('https://book.example.com/ch/1.html'), '');
      expect(novelTextOfPlayUrl(''), '');
    });
  });

  group('漫画图址容错解析', () {
    test('pics:// 载荷按约定拆', () {
      expect(
        comicImageUrlsOfPlayUrl('pics://https://a/1.jpg&&https://a/2.jpg'),
        ['https://a/1.jpg', 'https://a/2.jpg'],
      );
    });

    test('裸图址串也能认出来', () {
      expect(
        comicImageUrlsOfPlayUrl('https://a/1.jpg#https://a/2.png'),
        ['https://a/1.jpg', 'https://a/2.png'],
      );
    });

    test('章节页地址回空列表，不再越界抛异常', () {
      expect(comicImageUrlsOfPlayUrl('https://comic.example.com/ch/1'), isEmpty);
      expect(comicImageUrlsOfPlayUrl(''), isEmpty);
    });
  });
}
