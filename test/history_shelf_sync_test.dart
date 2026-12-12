import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/history_shelf_sync.dart';
import 'package:fqapp/services/shelf_store.dart';

MediaItem item(String id, String kind, {String title = '作品'}) => MediaItem(
  id: id,
  title: title,
  cover: '',
  author: '',
  badge: '',
  ep: '',
  kind: kind,
);

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('shelf_hist');
    Hive.init(dir.path);
    await ShelfStore.instance.init();
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('历史条目映射分区 kind 全覆盖', () {
    for (final kind in ['book', 'video', 'manju', 'manga', 'audio', 'film']) {
      final m = HistoryShelfSync.itemFromHistory({
        'id': 'x1',
        'kind': kind,
        'title': '标题',
        'time': 1000,
      });
      expect(m, isNotNull);
      expect(m!.kind, kind);
    }
    expect(HistoryShelfSync.itemFromHistory({'id': '', 'title': 't'}), isNull);
    expect(HistoryShelfSync.itemFromHistory({'id': 'a', 'title': ''}), isNull);
  });

  test('自动入架去重更新时间，手动收藏不降级', () async {
    final store = ShelfStore.instance;
    expect(await store.upsertAutoHistory([(item('1', 'video'), 1000)]), 1);
    expect(await store.upsertAutoHistory([(item('1', 'video'), 1000)]), 0);
    expect(await store.upsertAutoHistory([(item('1', 'video'), 2000)]), 1);
    var rec = store.records().single;
    expect(rec.auto, isTrue);
    expect(rec.addedAt.millisecondsSinceEpoch, 2000);

    await store.add(item('2', 'book'));
    expect(await store.upsertAutoHistory([(item('2', 'book'), 9999)]), 0);
    rec = store.records().firstWhere((r) => r.item.id == '2');
    expect(rec.auto, isFalse);
  });

  test('历史 source/badge 随自动入架落盘，异 kind 旧自动记录归位清掉', () async {
    final store = ShelfStore.instance;
    // 旧自动记录：影视作品当年记 kind=video、无 source，躺在短剧区。
    await store.upsertAutoHistory([(item('MUKD-599', 'video'), 1000)]);
    expect(store.records().single.item.kind, 'video');
    // 新历史带真实 kind + source：同一部只留 film 一份。
    final fromHistory = HistoryShelfSync.itemFromHistory({
      'id': 'MUKD-599',
      'kind': 'film',
      'title': '某片',
      'source': 'engine:filmsite',
      'time': 1000,
    })!;
    await store.upsertAutoHistory([(fromHistory, 1000)]);
    final records = store.records();
    expect(records, hasLength(1));
    expect(records.single.item.kind, 'film');
    expect(records.single.item.source, 'engine:filmsite');
  });

  test('删除自动条目墓碑防复活，再看更新时间重新入架', () async {
    final store = ShelfStore.instance;
    await store.upsertAutoHistory([(item('1', 'manga'), 1000)]);
    await store.removeKeys([ShelfStore.keyOf(item('1', 'manga'))]);
    expect(store.records(), isEmpty);
    expect(await store.upsertAutoHistory([(item('1', 'manga'), 1000)]), 0);
    expect(store.records(), isEmpty);
    expect(await store.upsertAutoHistory([(item('1', 'manga'), 3000)]), 1);
    expect(store.records().single.item.id, '1');
  });
}
