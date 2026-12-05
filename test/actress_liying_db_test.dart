// 丽影库族（苹果CMS六列）外来适配测试。
//
// 夹具是真 SQLite 文件（FfiDatabase 直开），建表语句与
// 索引逐字照扶桑丽影真库（前缀解出的 schema）；行数据
// 前 6 行是真库前缀里顺序可达的真行原值，后几行是补的
// 边界形态（多集/多线路/裸地址/空字段/分区分词专辑）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

import 'package:fqapp/actress/actress_foreign_db.dart';
import 'package:fqapp/actress/mounted_library.dart';

import 'actress_magnet_library_test.dart' show FfiDatabase;

const _createVideos = '''
CREATE TABLE videos (
    vod_id TEXT,
    vod_name TEXT,
    vod_pic TEXT,
    vod_remarks TEXT,
    type_name TEXT,
    vod_play_url TEXT
)''';

/// (vod_id, vod_name, vod_pic, vod_remarks, type_name, vod_play_url)
const _rows = <List<String>>[
  // —— 真库样本行（扶桑丽影前缀 rowid 1–6，值原样）——
  [
    'lol-110',
    'LOL-110 ロシアン素人AV初撮り 金髪パイパン美少女と生中出し性交 Bianka',
    'https://v-proxy.imgcaches.cc/images/av/c843e73dff3942f201b246cef0fc8bdf.jpg',
    'HD高清',
    '综合合集',
    '高清正片\$https://v-proxy.imgcaches.cc/c843e73dff3942f201b246cef0fc8bdf/c843e73dff3942f201b246cef0fc8bdf.m3u8',
  ],
  [
    'pmp-216',
    'PMP-216 コスプレみるきぃ コスプレ美少女と性交 CHIZURU - Chizuru',
    'https://v-proxy.imgcaches.cc/images/av/b6ae6df104f7499316953fd9a3b64fed.jpg',
    'HD高清',
    '综合合集',
    '高清正片\$https://v-proxy.imgcaches.cc/b6ae6df104f7499316953fd9a3b64fed/b6ae6df104f7499316953fd9a3b64fed.m3u8',
  ],
  [
    'tw-02695',
    'TW-02695 バンコク サッキー ファッキー Vol.8 - Linda',
    'https://v-proxy.imgcaches.cc/images/av/0d2642db25878806ab38f601b12a699a.jpg',
    'HD高清',
    '综合合集',
    '高清正片\$https://v-proxy.imgcaches.cc/0d2642db25878806ab38f601b12a699a/0d2642db25878806ab38f601b12a699a.m3u8',
  ],
  [
    'star-184',
    '芸能人 琴乃 AV引退',
    'https://v-proxy.imgcaches.cc/images/av/942609dd31949b0a682ca323101a4055.jpg',
    'HD高清',
    '琴乃专辑',
    '高清正片\$https://v-proxy.imgcaches.cc/942609dd31949b0a682ca323101a4055/942609dd31949b0a682ca323101a4055.m3u8',
  ],
  [
    'star-166',
    'STAR-166 芸能人 琴乃 ナマ姦 恥じらい・卑猥・情熱SEX',
    'https://v-proxy.imgcaches.cc/images/av/d33673772b1e194820e045ac58e5466c.jpg',
    'HD高清',
    '琴乃专辑',
    '高清正片\$https://v-proxy.imgcaches.cc/d33673772b1e194820e045ac58e5466c/d33673772b1e194820e045ac58e5466c.m3u8',
  ],
  [
    'star-046',
    'STAR-046 芸能人 琴乃 どすけべセックス4時間8コスプレプロデュース',
    'https://v-proxy.imgcaches.cc/images/av/6ab471a51c54a995aa6c7a8840a25e7f.jpg',
    'HD高清',
    '琴乃专辑',
    '高清正片\$https://v-proxy.imgcaches.cc/6ab471a51c54a995aa6c7a8840a25e7f/6ab471a51c54a995aa6c7a8840a25e7f.m3u8',
  ],
  // —— 边界形态（合成）——
  // 多集：# 分隔、集名$址。
  [
    'multi-001',
    '多集测试作品',
    'https://cdn.example.com/pic/multi.jpg',
    '中文字幕',
    '综合合集',
    '第1集\$https://cdn.example.com/a/1.m3u8#第2集\$https://cdn.example.com/a/2.m3u8',
  ],
  // 多线路：$$$ 分隔。
  [
    'multi-002',
    '多线路测试作品',
    '',
    'HD高清',
    '综合合集',
    '正片\$https://cdn1.example.com/x.m3u8\$\$\$备线\$https://cdn2.example.com/x.m3u8',
  ],
  // 裸地址（无集名无 $）。
  [
    'bare-001',
    '裸地址作品',
    '',
    'HD高清',
    '综合合集',
    'https://cdn.example.com/bare.m3u8',
  ],
  // 分区分词专辑：不能当女优。
  [
    'ama-001',
    '素人投稿作品',
    '',
    'HD高清',
    '素人专辑',
    '高清正片\$https://cdn.example.com/ama.m3u8',
  ],
  // 空播放/空封面。
  ['empty-001', '空字段作品', '', 'HD高清', '综合合集', ''],
  // 空分类：计入总数、不进分类清单。
  ['nocat-001', '无分类作品', '', 'HD高清', '', '高清正片\$https://cdn.example.com/nc.m3u8'],
];

Future<FfiDatabase> _buildFixture(Directory dir) async {
  final db = await FfiDatabase.open(path.join(dir.path, '扶桑丽影.db'));
  await db.execute(_createVideos);
  await db.execute('CREATE INDEX idx_type ON videos(type_name)');
  await db.execute('CREATE INDEX idx_name ON videos(vod_name)');
  for (final row in _rows) {
    await db.insert('videos', {
      'vod_id': row[0],
      'vod_name': row[1],
      'vod_pic': row[2],
      'vod_remarks': row[3],
      'type_name': row[4],
      'vod_play_url': row[5],
    });
  }
  return db;
}

void main() {
  group('女优提取（丽影规则）', () {
    test('专辑分类优先：琴乃专辑 → 琴乃', () {
      expect(
        extractLiyingActress(title: '芸能人 琴乃 AV引退', category: '琴乃专辑'),
        '琴乃',
      );
    });

    test('分区分词专辑不当女优', () {
      expect(liyingActressFromCategory('素人专辑'), '');
      expect(liyingActressFromCategory('综合专辑'), '');
      expect(liyingActressFromCategory('综合合集'), '');
    });

    test('标题尾段「 - 名字」', () {
      expect(
        liyingActressFromTitle('TW-02695 バンコク Vol.8 - Linda'),
        'Linda',
      );
      expect(
        liyingActressFromTitle('PMP-216 性交 CHIZURU - Chizuru'),
        'Chizuru',
      );
    });

    test('标题无分隔尾段不硬抠', () {
      expect(liyingActressFromTitle('LOL-110 生中出し性交 Bianka'), '');
      expect(liyingActressFromTitle('芸能人 琴乃 AV引退'), '');
    });
  });

  group('播放字段解析（parseLiyingPlayUrls）', () {
    test('单集名\$址', () {
      expect(parseLiyingPlayUrls('高清正片\$https://a.example.com/1.m3u8'), [
        'https://a.example.com/1.m3u8',
      ]);
    });

    test('多集＋多线路保序去重', () {
      expect(
        parseLiyingPlayUrls(
          '第1集\$https://a.example.com/1.m3u8#第2集\$https://a.example.com/2.m3u8'
          '\$\$\$备线\$https://a.example.com/1.m3u8',
        ),
        ['https://a.example.com/1.m3u8', 'https://a.example.com/2.m3u8'],
      );
    });

    test('裸地址与空形态', () {
      expect(parseLiyingPlayUrls('https://a.example.com/x.m3u8'), [
        'https://a.example.com/x.m3u8',
      ]);
      expect(parseLiyingPlayUrls(''), isEmpty);
      expect(parseLiyingPlayUrls(null), isEmpty);
    });
  });

  group('指纹与注册表', () {
    test('丽影六列命中丽影适配、不命中成果库', () {
      final fp = ForeignDbFingerprint({
        'videos': const [
          'vod_id',
          'vod_name',
          'vod_pic',
          'vod_remarks',
          'type_name',
          'vod_play_url',
        ],
      });
      expect(isOwnLibraryFingerprint(fp), isFalse);
      final adapter = foreignAdapterFor(fp);
      expect(adapter, isA<LiyingVideosAdapter>());
      expect(adapter!.formatName, contains('丽影'));
    });

    test('自家 videos（title/pic_url）守门不认', () {
      final fp = ForeignDbFingerprint({
        'videos': const ['title', 'pic_url', 'vod_name', 'vod_play_url'],
      });
      expect(const LiyingVideosAdapter().matches(fp), isFalse);
    });

    test('缺关键列不命中', () {
      final fp = ForeignDbFingerprint({
        'videos': const ['vod_id', 'vod_name', 'vod_pic'],
      });
      expect(foreignAdapterFor(fp), isNull);
    });

    test('成果库指纹仍走成果库（共存、顺序不变）', () {
      final fp = ForeignDbFingerprint({
        'results': const ['fanhao', 'magnet_list', 'video_url', 'title'],
        'tasks': const ['id'],
      });
      expect(foreignAdapterFor(fp), isA<CrawlerResultsAdapter>());
    });
  });

  group('丽影适配读取（真 SQLite 夹具）', () {
    late Directory tempDir;
    late FfiDatabase db;
    late ForeignDbWorksSource source;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('liying_db_test');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      db = await _buildFixture(tempDir);
      addTearDown(db.close);
      final fp = await ForeignDbFingerprint.read(db);
      final adapter = foreignAdapterFor(fp);
      expect(adapter, isA<LiyingVideosAdapter>());
      source = adapter!.open(db, fp);
    });

    test('总数＝全部行（不去重，空分类也算）', () async {
      expect(await source.count(), _rows.length);
    });

    test('一级分类计数：数多在前、空分类不进清单', () async {
      final categories = await source.mainCategories();
      expect(categories, [
        (name: '综合合集', count: 7),
        (name: '琴乃专辑', count: 3),
        (name: '素人专辑', count: 1),
      ]);
    });

    test('二级分类＝备注分组', () async {
      expect(await source.subCategories('综合合集'), [
        (name: 'HD高清', count: 6),
        (name: '中文字幕', count: 1),
      ]);
      expect(await source.count(mainCategory: '综合合集', subCategory: '中文字幕'), 1);
    });

    test('分页按 rowid 倒序（新在前）、字段映射齐全', () async {
      final page = await source.page(offset: 0, limit: 3);
      expect([for (final w in page) w.code], ['nocat-001', 'empty-001', 'ama-001']);
      final first = await source.page(
        mainCategory: '琴乃专辑',
        offset: 0,
        limit: 1,
      );
      final work = first.single;
      expect(work.code, 'star-046');
      expect(work.title, contains('STAR-046'));
      expect(work.cover, startsWith('https://v-proxy.imgcaches.cc/'));
      expect(work.actress, '琴乃');
      expect(work.dateText, '');
      expect(work.magnetUrls, isEmpty);
      expect(work.videoUrls.single, contains('6ab471a51c54a995aa6c7a8840a25e7f.m3u8'));
      // 播放字段原样透传（集名保留、域名不改）。
      expect(work.rawPlayField, startsWith('高清正片\$https://v-proxy.'));
    });

    test('多集字段透传后既有拆集认得出集名', () async {
      final works = await source.page(query: 'multi-001', offset: 0, limit: 1);
      final episodes = splitMountedPlayField(works.single.rawPlayField);
      expect([for (final e in episodes) e.name], ['第1集', '第2集']);
      expect(episodes.last.url, 'https://cdn.example.com/a/2.m3u8');
    });

    test('多线路字段透传后拆成两条线路', () async {
      final works = await source.page(query: 'multi-002', offset: 0, limit: 1);
      final episodes = splitMountedPlayField(works.single.rawPlayField);
      expect(episodes.length, 2);
      expect(episodes.first.sourceLabel, '线路1');
      expect(episodes.last.sourceLabel, '线路2');
    });

    test('裸地址不透传、走单线打包', () async {
      final works = await source.page(query: 'bare-001', offset: 0, limit: 1);
      final work = works.single;
      expect(work.rawPlayField, '');
      expect(work.videoUrls, ['https://cdn.example.com/bare.m3u8']);
    });

    test('女优清单：专辑与标题尾段两路汇总', () async {
      expect(await source.actresses(), [
        (name: '琴乃', count: 3),
        (name: 'Chizuru', count: 1),
        (name: 'Linda', count: 1),
      ]);
    });

    test('按女优分页＋三面搜索（番号/标题/女优名）', () async {
      final byActress = await source.page(actress: '琴乃', offset: 0, limit: 10);
      expect(byActress.length, 3);
      expect(await source.count(actress: '琴乃'), 3);

      final byCode = await source.page(query: 'STAR-166', offset: 0, limit: 5);
      expect(byCode.single.code, 'star-166');

      final byTitle = await source.page(query: 'バンコク', offset: 0, limit: 5);
      expect(byTitle.single.code, 'tw-02695');

      final byActressName = await source.page(query: 'linda', offset: 0, limit: 5);
      expect(byActressName.single.code, 'tw-02695');
    });

    test('空播放作品如实空线、不编造', () async {
      final works = await source.page(query: 'empty-001', offset: 0, limit: 1);
      expect(works.single.videoUrls, isEmpty);
      expect(works.single.rawPlayField, '');
    });
  });
}
