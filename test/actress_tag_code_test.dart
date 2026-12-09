import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_tag_code.dart';

void main() {
  test('标签关联番号：记录合并去重、按标签筛、AND 筛选', () {
    final index = TagCodeIndex();
    expect(index.record('SSIS-001', ['巨乳', ' 单体作品 ', '巨乳', '']), true);
    expect(index.record('ssis001', ['中文字幕']), true);
    expect(index.record('SSIS-001', ['巨乳']), false);
    index.record('IPX-002', ['巨乳', '人妻']);
    expect(index.tagsForCode('SSIS001'), containsAll(['巨乳', '中文字幕']));
    expect(index.codesForTag('巨乳').length, 2);
    expect(index.codesForTags(['巨乳', '人妻']).length, 1);
    expect(index.codesForTags(const []).length, 2);
    expect(index.tagCounts().first, ('巨乳', 2));
  });

  test('索引 JSON 往返', () {
    final index = TagCodeIndex()..record('ABC-123', ['制服', '巨乳']);
    final restored = TagCodeIndex.fromJson(index.toJson());
    expect(restored.codesForTag('制服').length, 1);
    expect(restored.tagsForCode('abc123'), ['制服', '巨乳']);
  });

  test('筛选面板分组归组', () {
    expect(tagFilterGroupOf('人妻'), '角色');
    expect(tagFilterGroupOf('制服'), '服装');
    expect(tagFilterGroupOf('巨乳'), '体型');
    expect(tagFilterGroupOf('中出'), '行为');
    expect(tagFilterGroupOf('调教'), '玩法');
    expect(tagFilterGroupOf('出轨'), '主题');
    expect(tagFilterGroupOf('未知标签'), '其他');
  });
}
