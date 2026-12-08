// 蜘蛛爬取四字段（2026-12-08 用户令）：标题 / 详情页 / 封面 / 播放链接，
// 实时保存；老库要能自动补 detail_url 列，不重建、不迁移。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

import 'package:fqapp/actress/whos_crawl_settings.dart';
import 'package:fqapp/actress/whos_crawl_store.dart';
import 'package:fqapp/actress/whos_parse.dart';
import 'package:fqapp/actress/whos_spider_crawl.dart';

import 'whos_crawl_engine_test.dart' show FfiWhosDbExecutor;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('记录层带上详情页，并原样往返 JSON', () {
    const record = WhosVideoRecord(
      code: 'v1',
      title: '片名',
      pic: 'https://img/cover.jpg',
      hash: '',
      m3u8: 'https://cdn/a.m3u8',
      page: 2,
      detailUrl: 'https://site/vod/v1',
    );
    final restored = WhosVideoRecord.fromJson(record.toJson());
    expect(restored.detailUrl, 'https://site/vod/v1');
    expect(restored.title, '片名');
    expect(restored.pic, 'https://img/cover.jpg');
    expect(restored.m3u8, 'https://cdn/a.m3u8');
  });

  test('老库没有 detail_url 列时自动补列，四字段同一行写进去', () async {
    final root = await Directory.systemTemp.createTemp('spider_detail_url');
    addTearDown(() async {
      try {
        await root.delete(recursive: true);
      } catch (_) {}
    });
    final saveDir = Directory(path.join(root.path, 'save'));
    await saveDir.create(recursive: true);
    final workDir = Directory(path.join(root.path, 'work'));
    await workDir.create(recursive: true);

    final store = WhosCrawlStore(workDir);
    await store.open();
    await store.appendSpiderVideoPage(
      siteId: 'film-site',
      categoryId: 'cat1',
      categoryName: '分类一',
      page: 1,
      records: const [
        WhosVideoRecord(
          code: 'a1',
          title: '第一部',
          pic: 'https://img/1.jpg',
          hash: '',
          m3u8: 'https://cdn/1.m3u8',
          page: 1,
          detailUrl: 'https://site/detail/a1',
        ),
      ],
    );

    // 先手搓一个「老库」：videos 表没有 detail_url 列。
    final dbPath = WhosSavePath.dbPathOf(saveDir.path);
    final executor = await FfiWhosDbExecutor.open(dbPath);
    await executor.execute(
      'CREATE TABLE IF NOT EXISTS videos ('
      'vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, '
      'vod_remarks TEXT, vod_pubdate TEXT, vod_area TEXT, vod_year TEXT, '
      'vod_content TEXT, vod_play_from TEXT, vod_play_url TEXT, '
      'type_name TEXT, created_at TEXT)',
    );
    await executor.close();

    final merger = WhosSpiderLibraryMerger(
      executorFactory: (p) => FfiWhosDbExecutor.open(p),
    );
    final result = await merger.merge(store: store, saveDir: saveDir.path);
    expect(result.ok, isTrue, reason: result.error ?? '');

    final check = await FfiWhosDbExecutor.open(dbPath);
    final rows = await check.query(
      'SELECT vod_id, title, pic_url, m3u8_url, detail_url FROM videos',
    );
    await check.close();
    expect(rows, hasLength(1));
    expect(rows.first['title'], '第一部');
    expect(rows.first['pic_url'], 'https://img/1.jpg');
    expect(rows.first['m3u8_url'], 'https://cdn/1.m3u8');
    expect(rows.first['detail_url'], 'https://site/detail/a1');
  });
}
