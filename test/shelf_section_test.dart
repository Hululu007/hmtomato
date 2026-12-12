import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/library_page.dart';
import 'package:fqapp/services/source_registry.dart';

MediaItem _item({
  required String id,
  String kind = 'book',
  String source = '',
  String badge = '',
  String title = '某片',
}) => MediaItem(
  id: id,
  title: title,
  cover: '',
  author: '',
  badge: badge,
  ep: '',
  kind: kind,
  source: source,
);

void main() {
  group('书架分区', () {
    test('演员库旧收藏（只剩 code: 前缀、kind 记成 book）归影视并认作演员库', () {
      final item = _item(id: 'code:ROE-490', kind: 'book');
      expect(isActressShelfItem(item), isTrue);
      expect(shelfSectionOf(item), ShelfSection.film);
      expect(shelfFilmSourceOf(item), '演员库');
    });

    test('演员库新收藏（source 带 actress: 前缀）归影视', () {
      final item = _item(
        id: 'code:ROE-490',
        kind: 'film',
        source: 'actress:code:ROE-490',
      );
      expect(isActressShelfItem(item), isTrue);
      expect(shelfSectionOf(item), ShelfSection.film);
    });

    test('演员库本地作品（local:vodId）归影视', () {
      final item = _item(id: 'local:7788', kind: 'audio');
      expect(isActressShelfItem(item), isTrue);
      expect(shelfSectionOf(item), ShelfSection.film);
    });

    test('本地导入书 local:book… 不当作演员库，仍归小说', () {
      final item = _item(id: 'local:book:abc', kind: 'book');
      expect(isActressShelfItem(item), isFalse);
      expect(shelfSectionOf(item), ShelfSection.novel);
    });

    test('裸 kind 分区：film 影视、video/manju 短剧、漫画 / 音频各自归位', () {
      expect(shelfSectionOf(_item(id: '1', kind: 'film')), ShelfSection.film);
      expect(shelfSectionOf(_item(id: '2', kind: 'video')), ShelfSection.drama);
      expect(shelfSectionOf(_item(id: '3', kind: 'manju')), ShelfSection.drama);
      expect(shelfSectionOf(_item(id: '4', kind: 'manga')), ShelfSection.comic);
      expect(shelfSectionOf(_item(id: '5', kind: 'audio')), ShelfSection.audio);
      expect(shelfSectionOf(_item(id: '6', kind: 'book')), ShelfSection.novel);
    });

    test('来源站没登记时按 kind 兜底，不把书丢进影视', () {
      final item = _item(
        id: 'engine:gone-site:12345',
        source: 'engine:gone-site:12345',
        kind: 'book',
      );
      expect(shelfSectionOf(item), ShelfSection.novel);
      expect(shelfFilmSourceOf(item), '其他站点');
    });

    test('影视站旧收藏（kind 记成 video、id 带 engine:）归影视不进短剧', () {
      // 2026-12-12 用户实报：短剧 tab 混着 AV 作品。老记录 source
      // 已丢、kind=video，只剩 id 里的站身份。
      final item = _item(id: 'engine:filmsite:MUKD-599', kind: 'video');
      expect(shelfSectionOf(item), ShelfSection.film);
    });

    test('短剧站旧收藏（站 id 在短剧集）仍归短剧', () {
      final item = _item(id: 'engine:hongguo:12345', kind: 'video');
      expect(shelfSectionOf(item), ShelfSection.drama);
    });

    test('网盘条目归影视：source 与 id 两种形状都认', () {
      expect(
        shelfSectionOf(
          _item(id: 'pan115:file1', kind: 'video', source: 'cloud:pan115'),
        ),
        ShelfSection.film,
      );
      expect(
        shelfSectionOf(_item(id: 'pikpak:file2', kind: 'video')),
        ShelfSection.film,
      );
    });

    test('badge 明说短剧归短剧（番茄原生追剧）', () {
      final item = _item(id: '98765', kind: 'video', badge: '短剧');
      expect(shelfSectionOf(item), ShelfSection.drama);
    });

    group('来源站已登记时按站分型（kind 记错也不串区）', () {
      setUp(() {
        SourceRegistry.instance.debugSetCustomForTest([
          const SourceEntry(
            id: 'filmsite',
            name: '某影视站',
            kind: SourceKind.pyImport,
            extra: {'contentType': 'video'},
          ),
          const SourceEntry(
            id: 'dramasite',
            name: '某短剧站',
            kind: SourceKind.pyImport,
            extra: {'contentType': 'video'},
          ),
          const SourceEntry(
            id: 'novelsite',
            name: '某小说站',
            kind: SourceKind.pyImport,
            extra: {'contentType': 'novel'},
          ),
          const SourceEntry(
            id: 'mixedsite',
            name: '综合站',
            kind: SourceKind.pyImport,
            extra: {'contentType': 'mixed'},
          ),
        ]);
      });
      tearDown(() => SourceRegistry.instance.debugResetForTest());

      test('影视站 video 条目归影视，短剧站归短剧', () {
        expect(
          shelfSectionOf(_item(id: 'engine:filmsite:1', kind: 'video')),
          ShelfSection.film,
        );
        expect(
          shelfSectionOf(_item(id: 'engine:dramasite:1', kind: 'video')),
          ShelfSection.drama,
        );
      });

      test('小说站条目 kind 误记 video 也归小说', () {
        expect(
          shelfSectionOf(_item(id: 'engine:novelsite:1', kind: 'video')),
          ShelfSection.novel,
        );
      });

      test('综合站按条目 kind 分：书归小说、视频归影视', () {
        expect(
          shelfSectionOf(_item(id: 'engine:mixedsite:1', kind: 'book')),
          ShelfSection.novel,
        );
        expect(
          shelfSectionOf(_item(id: 'engine:mixedsite:2', kind: 'video')),
          ShelfSection.film,
        );
      });
    });
  });
}
