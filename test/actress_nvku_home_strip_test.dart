import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_nvku_page.dart';
import 'package:fqapp/widgets/film_strip/hourly_rotation.dart';

Drama work(String id, {String cover = 'c.jpg', String folderId = ''}) =>
    Drama(id: id, source: 'local', title: id, cover: cover, kind: folderId.isEmpty ? 'video' : 'folder');

void main() {
  test('首页胶卷池只留有封面非文件夹作品且封顶60', () {
    final pool = nvkuHomeStripPool([
      work('a'),
      work('b', cover: ''),
      work('c', folderId: 'f1'),
      for (var i = 0; i < 70; i++) work('w$i'),
    ]);
    expect(pool.first.id, 'a');
    expect(pool.any((d) => d.id == 'b' || d.id == 'c'), isFalse);
    expect(pool.length, lessThanOrEqualTo(60));
  });

  test('首页胶卷每小时取样8张同小时稳定', () {
    final pool = [for (var i = 0; i < 40; i++) work('w$i')];
    final a = hourlySample(pool, 8, salt: 'nvku-home-strip');
    final b = hourlySample(pool, 8, salt: 'nvku-home-strip');
    expect(a.map((d) => d.id), b.map((d) => d.id));
    expect(a.length, 8);
  });
}
