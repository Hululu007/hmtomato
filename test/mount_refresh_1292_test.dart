// 12.92 挂载实时更新批验收（2026-12-12 用户令）：
// 1. MountedLibraryStore 添加/取消挂载 bump revision，重复
//    添加不 bump。
// 2. 本地数据库页内嵌形态：别处（模拟「我的」数据库管理）
//    添加挂载后不重进即从空态切到浏览器，取消挂载即回空态。
// 3. 「全部分类」行整行删（2026-12-12 用户令）：分类图标
//    ＋⋮ 菜单登记给宿主顶栏（错误态下也够得着，功能不丢），
//    页面里不再有「全部分类」胶囊行。
// 4. 挂载封面 who's 老域名展示改写现用域名，别家不动。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_local_db_page.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:path/path.dart' as path;

import 'actress_fixtures.dart';

Future<void> _until(
  WidgetTester tester,
  bool Function() ready, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late LocalStore localStore;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mount_refresh_1292');
    localStore = LocalStore();
  });

  tearDown(() async {
    localStore.dispose();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  MountedLibraryStore storeIn(String sub) => MountedLibraryStore(
    directoryResolver: () async => Directory(path.join(tmp.path, sub)),
  );

  test('添加/取消挂载 bump revision，重复添加不 bump', () async {
    final store = storeIn('reg1');
    final db = File(path.join(tmp.path, '东岛影集.db'));
    await db.writeAsBytes(List<int>.filled(1024, 7));

    expect(store.revision.value, 0);
    await store.mount(db.path);
    expect(store.revision.value, 1);
    await store.mount(db.path);
    expect(store.revision.value, 1, reason: '重复添加登记没变，不通知');
    await store.unmount(db.path);
    expect(store.revision.value, 2);
    await store.unmount(db.path);
    expect(store.revision.value, 2, reason: '取消不存在的登记不通知');
  });

  testWidgets('别处添加挂载本地页立即显、取消立即回空态', (tester) async {
    final store = storeIn('reg2');
    late final File db;
    await tester.runAsync(() async {
      db = File(path.join(tmp.path, '东岛影集.db'));
      await db.writeAsBytes(List<int>.filled(1024, 7));
    });

    // 宿主顶栏模拟：本地页登记的分类图标＋⋮ 摆在 AppBar。
    final topBarActions = ValueNotifier<List<Widget>>(const []);
    addTearDown(topBarActions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              ValueListenableBuilder<List<Widget>>(
                valueListenable: topBarActions,
                builder: (context, actions, _) =>
                    Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ],
          ),
          body: ActressLocalDbPage(
            repository: FixtureRepository(),
            store: localStore,
            mountStore: store,
            effectivePath: () async => '',
            openManagePage: () => const SizedBox.shrink(),
            topBarActions: topBarActions,
            embedded: true,
          ),
        ),
      ),
    );
    await _until(
      tester,
      () => find.byKey(const ValueKey('local-db-empty')).evaluate().isNotEmpty,
    );
    expect(find.text('还没有挂载库'), findsOneWidget);

    // 模拟从「我的」数据库管理添加挂载：只动登记存储，
    // 不重建/不重进本页。
    await tester.runAsync(() => store.mount(db.path));
    await _until(
      tester,
      () => find.byKey(const ValueKey('local-db-empty')).evaluate().isEmpty,
    );
    expect(find.text('还没有挂载库'), findsNothing);
    // 分类图标＋⋮ 登记到宿主顶栏（假 db 读不出走错误态，
    // 菜单仍够得着）；「全部分类」胶囊行已整行删除。
    await _until(
      tester,
      () => find.byKey(const ValueKey('local-db-menu')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const ValueKey('local-db-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('mounted-category-open')), findsOneWidget);
    expect(find.text('全部分类'), findsNothing);

    // 别处取消挂载：立即回空态。
    await tester.runAsync(() => store.unmount(db.path));
    await _until(
      tester,
      () => find.byKey(const ValueKey('local-db-empty')).evaluate().isNotEmpty,
    );
    expect(find.text('还没有挂载库'), findsOneWidget);
  });

  test('封面老域名展示改写现用域名，别家与相对路径不动', () {
    expect(
      mountedCoverDisplayUrl('https://v-proxy.imgcaches.cc/cover/abc.jpg?x=1'),
      'https://v.hersav.me/cover/abc.jpg?x=1',
    );
    expect(
      mountedCoverDisplayUrl('//v-proxy.imgcaches.cc/cover/abc.jpg'),
      'https://v.hersav.me/cover/abc.jpg',
    );
    expect(
      mountedCoverDisplayUrl('https://img.example.com/cover/abc.jpg'),
      'https://img.example.com/cover/abc.jpg',
    );
    expect(mountedCoverDisplayUrl(''), '');
    expect(mountedCoverDisplayUrl('/cover/abc.jpg'), '/cover/abc.jpg');

    const item = MountedLibraryItem(
      rowKey: 'k1',
      title: 'FSET-223',
      cover: 'http://v-proxy.imgcaches.cc/pic/fset223.jpg',
      category: '综合合集',
      rawPlay: '',
    );
    expect(item.displayCover, 'http://v.hersav.me/pic/fset223.jpg');
  });
}
