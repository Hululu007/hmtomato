import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/drama_playback.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/drama_site_play.dart';
import 'package:fqapp/services/drama_sites.dart';
import 'package:fqapp/services/engine_site_content.dart';
import 'package:fqapp/services/shell_proxy_url.dart';

class _FakeClient extends DramaSiteContentClient {
  String lastCategory = '';
  int lastPage = 0;

  @override
  Future<List<DramaSiteCategory>> categories() async => const [
    DramaSiteCategory('models', '女优'),
  ];

  @override
  Future<DramaSiteCatalogPage> catalog(String categoryId, int page) async {
    lastCategory = categoryId;
    lastPage = page;
    return const DramaSiteCatalogPage(
      items: [
        DramaSiteItem(
          id: 'https://jable.tv/videos/abc-001/',
          title: 'ABC-001 完整标题',
          cover: 'https://cdn.example.com/a.jpg',
        ),
      ],
      hasMore: true,
    );
  }

  @override
  Future<DramaSiteDetail> detail(String seriesId) async => DramaSiteDetail(
    id: seriesId,
    title: 'detail',
    cover: '',
    episodes: const [],
  );

  @override
  Future<DramaPlaySource> playSource(DramaSiteEpisode episode) async =>
      const DramaPlaySource(url: 'https://cdn.example.com/x.m3u8');
}

void main() {
  test('py/Java folder 卡保留下钻语义、真实分类与封面 Referer', () {
    final items = parseTvboxItems({
      'list': [
        {
          'vod_id': 'https://jable.tv/models/azumi-nakama/',
          'vod_name': '仲間あずみ',
          'vod_pic': 'https://cdn.example.com/models/nakama.jpg@Referer=https://jable.tv/',
          'vod_remarks': '88 部',
          'vod_tag': 'folder',
          'kind': 'folder',
          'folder_id': 'https://jable.tv/models/azumi-nakama/',
          'type_name': '女优',
          'category': '不应优先',
          'vod_class': '也不应优先',
        },
      ],
    });
    expect(items.single.isFolder, isTrue);
    expect(items.single.drillId, 'https://jable.tv/models/azumi-nakama/');
    expect(items.single.cover, 'https://cdn.example.com/models/nakama.jpg');
    expect(items.single.picHeaders['Referer'], 'https://jable.tv/');
    expect(items.single.coverHeaders['Referer'], 'https://jable.tv/');
    expect(items.single.category, '女优');
    expect(items.single.typeName, '女优');
    expect(isGenericFolderDrillDown(items.single), isTrue);
  });

  test('分类字段优先级 type_name > category > vod_class', () {
    String catOf(Map<String, dynamic> row) => parseTvboxItems({
      'list': [
        {'vod_id': '1', 'vod_name': 'x', ...row},
      ],
    }).single.category;
    expect(catOf({'category': '热门', 'vod_class': '标签'}), '热门');
    expect(catOf({'vod_class': '最新更新'}), '最新更新');
    expect(catOf({}), '');
  });

  test('海阔 folder 卡保留 @rule 下钻、分类与封面头', () {
    final items = haikuoMapCatalogItems([
      {
        'title': '仲間あずみ',
        'pic_url': 'https://cdn.example.com/models/nakama.jpg@Referer=https://jable.tv/',
        'desc': '皇帝影院 · 女优 · 88部',
        'url': 'https://jable.tv/models/azumi-nakama/?from=fypage@rule=.js:listFn()',
        'col_type': 'movie_3',
        'kind': 'folder',
        'vod_tag': 'folder',
        'type_name': '女优',
        'folder_id': 'https://jable.tv/models/azumi-nakama/?from=fypage@rule=.js:listFn()',
        'extra': {'kind': 'folder'},
      },
    ], fromSearch: false);
    expect(items.single.isFolder, isTrue);
    expect(items.single.drillId, contains('@rule='));
    expect(items.single.cover, 'https://cdn.example.com/models/nakama.jpg');
    expect(items.single.picHeaders['Referer'], 'https://jable.tv/');
    expect(items.single.category, '女优');
  });

  test('FolderDrillContentClient 以 folderId 取作品网格', () async {
    final fake = _FakeClient();
    final rooted = FolderDrillContentClient(
      fake,
      'https://jable.tv/models/azumi-nakama/',
      '仲間あずみ',
    );
    final cats = await rooted.categories();
    expect(cats.single.id, 'https://jable.tv/models/azumi-nakama/');
    expect(cats.single.name, '仲間あずみ');
    final page = await rooted.catalog(cats.single.id, 2);
    expect(fake.lastCategory, 'https://jable.tv/models/azumi-nakama/');
    expect(fake.lastPage, 2);
    expect(page.items.single.title, contains('完整标题'));
  });

  test('resolveCoverUrl 拆 @Referer 老式头并合并 extraHeaders', () {
    final resolved = resolveCoverUrl(
      'https://cdn.example.com/a.jpg@Referer=https://jable.tv/',
    );
    expect(resolved.url, 'https://cdn.example.com/a.jpg');
    expect(resolved.headers?['Referer'], 'https://jable.tv/');
    final merged = resolveCoverUrl(
      'https://cdn.example.com/a.jpg',
      extraHeaders: const {'Referer': 'https://jable.tv/'},
    );
    expect(merged.headers?['Referer'], 'https://jable.tv/');
  });

  test('MediaItem.categoryLabel 随 copyWith 保留', () {
    final item = MediaItem(
      id: '1',
      title: 'x',
      cover: '',
      author: '',
      badge: '',
      ep: '',
      kind: 'film',
      categoryLabel: '热门',
    );
    expect(item.copyWith(title: 'y').categoryLabel, '热门');
  });
}
