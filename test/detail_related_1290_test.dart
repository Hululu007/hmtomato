import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/actress/actress_javdb_api.dart' show JavdbMovie;
import 'package:fqapp/cloud_drive/cloud_drive_client.dart';
import 'package:fqapp/cloud_drive/cloud_drive_models.dart';
import 'package:fqapp/cloud_drive/cloud_drive_types.dart';
import 'package:fqapp/cloud_drive/pan_strm_virtual_library.dart';
import 'package:fqapp/services/detail_related_items.dart';
import 'package:fqapp/services/drama_site_content.dart';

class _FakeGateway implements CloudCatalogGateway {
  _FakeGateway(this.items);
  final List<Drama> items;

  @override
  Future<CatalogPage> catalog({
    required String source,
    required int page,
    required String query,
    required String category,
  }) async => CatalogPage(items);

  @override
  Future<DramaDetail> detail(Drama drama) => throw UnimplementedError();

  @override
  Future<PlaybackPlan> resolve(Drama drama, Episode episode) =>
      throw UnimplementedError();

  @override
  Future<bool> seedFileEntry({
    required String providerId,
    required CloudDriveFile file,
  }) async => false;
}

void main() {
  group('网盘文件夹条目带 kind（12.90 定根）', () {
    test('catalog 文件夹条目 kind=folder 且 isFolder，视频条目不是', () async {
      final client = CloudDriveContentClient(
        providerId: '115',
        gateway: _FakeGateway([
          Drama(
            id: 'cloud:115:folder:all',
            source: 'cloud:115',
            title: '全部',
            kind: 'folder',
            folderId: '__all__',
          ),
          Drama(
            id: 'cloud:115:folder:recent',
            source: 'cloud:115',
            title: '最近接收',
            kind: 'folder',
            folderId: 'recent',
          ),
          Drama(
            id: 'cloud:115:file1',
            source: 'cloud:115',
            title: 'MIDA-817.mp4',
            cover: 'https://img.example/cover.jpg',
          ),
        ]),
      );
      final page = await client.catalog('all', 1);
      expect(page.items[0].kind, 'folder');
      expect(page.items[0].folderId, '__all__');
      expect(page.items[0].isFolder, isTrue);
      expect(page.items[1].isFolder, isTrue);
      expect(page.items[2].isFolder, isFalse);
      // 推荐过滤口径：只剩视频。
      final videos = page.items.where((item) => !item.isFolder).toList();
      expect(videos.map((item) => item.title), ['MIDA-817.mp4']);
    });

    test('DramaSiteItem 只带 folderId 也判目录卡', () {
      const item = DramaSiteItem(
        id: 'x',
        title: '分类',
        cover: '',
        folderId: 'cat1',
      );
      expect(item.isFolder, isTrue);
    });
  });

  group('关联推荐映射', () {
    test('本地库行：排除本片、去重、带封面与 actress 前缀', () {
      final items = relatedItemsFromDbRows(
        [
          {'vodId': 'mida-817', 'title': '本片', 'pic': 'a.jpg'},
          {
            'vodId': 'mida-818',
            'title': '同女优一',
            'pic': 'b.jpg',
            'actress': '风见渚',
          },
          {'vodId': 'MIDA-818', 'title': '重复', 'pic': 'c.jpg'},
          {'vodId': '', 'title': '无番号'},
          {'vodId': 'ssis-001', 'title': '', 'pic': 'd.jpg'},
        ],
        selfCode: 'MIDA-817',
      );
      expect(items.length, 1);
      expect(items.single.id, 'actress:MIDA-818');
      expect(items.single.cover, 'b.jpg');
      expect(items.single.remark, '风见渚');
      expect(items.single.isFolder, isFalse);
    });

    test('JavDB 关联：排除本片、去重、带封面', () {
      final items = relatedItemsFromJavdbMovies(
        const [
          JavdbMovie(
            id: '1',
            number: 'MIDA-817',
            title: '本片',
            coverUrl: 'a.jpg',
          ),
          JavdbMovie(
            id: '2',
            number: 'DANDYA-049',
            title: '相关一',
            coverUrl: 'b.jpg',
            releaseDate: '2024-01-01',
          ),
          JavdbMovie(id: '3', number: '', title: '无番号'),
        ],
        selfCode: 'mida-817',
      );
      expect(items.length, 1);
      expect(items.single.id, 'actress:DANDYA-049');
      expect(items.single.cover, 'b.jpg');
    });

    test('本地库够数不打在线：detail related + works 补齐上限', () async {
      final calls = <String>[];
      Future<Map<String, dynamic>> fakeHandle(
        Map<String, dynamic> request,
      ) async {
        calls.add(request['op'].toString());
        if (request['op'] == 'detail') {
          return {
            'ok': true,
            'item': {
              'related': [
                {'vodId': 'aaa-001', 'title': '同女优一', 'pic': 'a.jpg'},
                {'vodId': 'aaa-002', 'title': '同女优二', 'pic': 'b.jpg'},
              ],
            },
          };
        }
        if (request['op'] == 'works') {
          expect(request['actress'], '风见渚');
          return {
            'ok': true,
            'items': [
              {'vodId': 'aaa-002', 'title': '重复', 'pic': 'b.jpg'},
              {'vodId': 'aaa-003', 'title': '同女优三', 'pic': 'c.jpg'},
            ],
          };
        }
        return {'ok': false};
      }

      final items = await loadDetailRelatedItems(
        code: 'MIDA-817',
        actressNames: const ['风见渚'],
        limit: 3,
        dbHandle: fakeHandle,
      );
      expect(items.map((item) => item.id), [
        'actress:AAA-001',
        'actress:AAA-002',
        'actress:AAA-003',
      ]);
      expect(calls, ['detail', 'works']);
    });

    test('番号与演员都空回空，不取数', () async {
      var called = false;
      final items = await loadDetailRelatedItems(
        code: '',
        dbHandle: (_) async {
          called = true;
          return {'ok': false};
        },
      );
      expect(items, isEmpty);
      expect(called, isFalse);
    });
  });

  group('strm 同步指纹（12.90 提速）', () {
    PanStrmVirtualEntry entry(String key, String title) =>
        PanStrmVirtualEntry(
          itemKey: key,
          providerId: '115',
          itemId: key,
          fileName: '$title.mp4',
          title: title,
          cover: '',
          categoryId: 'coded',
          actresses: const [],
          maker: '',
          code: '',
        );

    test('同条目集指纹稳定，条目变化指纹变', () {
      final a = [entry('k1', '一'), entry('k2', '二')];
      final b = [entry('k1', '一'), entry('k2', '二')];
      final c = [entry('k1', '一'), entry('k2', '二改')];
      final d = [entry('k1', '一')];
      expect(
        PanStrmVirtualLibrary.entriesFingerprint(a),
        PanStrmVirtualLibrary.entriesFingerprint(b),
      );
      expect(
        PanStrmVirtualLibrary.entriesFingerprint(a),
        isNot(PanStrmVirtualLibrary.entriesFingerprint(c)),
      );
      expect(
        PanStrmVirtualLibrary.entriesFingerprint(a),
        isNot(PanStrmVirtualLibrary.entriesFingerprint(d)),
      );
    });
  });
}
