import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/mixed_layout.dart';

DramaSiteItem item(String id, {String col = '', String cover = 'c'}) =>
    DramaSiteItem(
      id: id,
      title: '标题$id',
      cover: cover.isEmpty ? '' : 'http://img/$cover',
      colType: col,
    );

void main() {
  group('混排分段', () {
    test('banner 一条一段，不与后面的网格并段', () {
      final blocks = buildMixedBlocks([
        item('a', col: 'banner'),
        item('b', col: 'movie_3'),
        item('c', col: 'movie_3'),
      ]);
      expect(blocks.length, 2);
      expect(blocks[0].kind, MixedBlockKind.banner);
      expect(blocks[0].items.length, 1);
      expect(blocks[0].columns, 1);
      expect(blocks[1].kind, MixedBlockKind.grid);
      expect(blocks[1].columns, 3);
      expect(blocks[1].items.map((e) => e.id), ['b', 'c']);
    });

    test('连续同版式合成一段，换版式就开新段', () {
      final blocks = buildMixedBlocks([
        item('a', col: 'movie_3'),
        item('b', col: 'movie_3'),
        item('c', col: 'movie_2'),
        item('d', col: 'movie_3'),
      ]);
      expect(blocks.length, 3);
      expect(blocks[0].columns, 3);
      expect(blocks[0].startIndex, 0);
      expect(blocks[1].columns, 2);
      expect(blocks[1].startIndex, 2);
      expect(blocks[2].columns, 3);
      expect(blocks[2].startIndex, 3);
    });

    test('单列影视卡走横条，文字行单独一段，图集单列走通栏', () {
      final blocks = buildMixedBlocks([
        item('a', col: 'movie_1_left_pic'),
        item('b', col: 'movie_1_left_pic'),
        item('c', col: 'text_2'),
        item('d', col: 'pic_1'),
        item('e', col: 'pic_4'),
      ]);
      expect(blocks[0].kind, MixedBlockKind.row);
      expect(blocks[0].items.length, 2);
      expect(blocks[1].kind, MixedBlockKind.text);
      expect(blocks[2].kind, MixedBlockKind.banner);
      expect(blocks[3].kind, MixedBlockKind.grid);
      expect(blocks[3].columns, 4);
    });

    test('条目没声明版式时取规则级；都没有按兜底列数', () {
      final withRule = buildMixedBlocks([
        item('a'),
        item('b'),
      ], ruleColType: 'movie_2');
      expect(withRule.length, 1);
      expect(withRule.first.kind, MixedBlockKind.grid);
      expect(withRule.first.columns, 2);

      final noRule = buildMixedBlocks([item('a')], fallbackColumns: 4);
      expect(noRule.first.columns, 4);
    });

    test('条目自己的声明压过规则级（官方条目级优先语义）', () {
      final blocks = buildMixedBlocks([
        item('a', col: 'banner'),
        item('b'),
        item('c'),
      ], ruleColType: 'movie_3');
      expect(blocks[0].kind, MixedBlockKind.banner);
      expect(blocks[1].kind, MixedBlockKind.grid);
      expect(blocks[1].columns, 3);
      expect(blocks[1].items.length, 2);
    });

    test('空列表不分段', () {
      expect(buildMixedBlocks(const []), isEmpty);
    });
  });

  group('要不要混排', () {
    test('有任意条目声明版式就要', () {
      expect(
        itemsNeedMixedLayout([item('a', col: 'movie_3')]),
        isTrue,
      );
    });

    test('规则级是多列网格时不必混排（老网格等价）', () {
      expect(
        itemsNeedMixedLayout([item('a')], ruleColType: 'movie_3'),
        isFalse,
      );
    });

    test('规则级是单列/文字时也要混排', () {
      expect(itemsNeedMixedLayout([item('a')], ruleColType: 'movie_1'), isTrue);
      expect(itemsNeedMixedLayout([item('a')], ruleColType: 'text_1'), isTrue);
    });

    test('什么都没声明不混排', () {
      expect(itemsNeedMixedLayout([item('a')]), isFalse);
      expect(itemsNeedMixedLayout(const []), isFalse);
    });
  });
}
