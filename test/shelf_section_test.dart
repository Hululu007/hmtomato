import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/library_page.dart';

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

    test('视频条目归影视，漫画 / 音频各自归位', () {
      expect(shelfSectionOf(_item(id: '1', kind: 'film')), ShelfSection.film);
      expect(shelfSectionOf(_item(id: '2', kind: 'video')), ShelfSection.film);
      expect(shelfSectionOf(_item(id: '3', kind: 'manju')), ShelfSection.film);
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
  });
}
