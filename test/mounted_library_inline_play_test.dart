// 挂载库详情页页内嵌播验收（2026-12-05 同查同改）：
// 1. 生产接线（不注入 onPlay）点集 → 播放落在本页舞台的
//    ActressInlinePlayer 里，不推 KernelPlayerPage 播放页。
// 2. 舞台播放键同路：点键起第一条点播集、同样页内播。
// 3. 起播地址是仓储 resolve 加工后的地址（夹具仓储回合成
//    地址），历史键与跳页时代同值（actress:mounted:…）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_inline_player.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/actress/mounted_library_detail_page.dart';
import 'package:fqapp/pages/kernel_player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress_fixtures.dart';
import 'support/controlled_player.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late LocalStore store;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync();
    addTearDown(() => temp.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
    SharedPreferences.setMockInitialValues({});
    store = LocalStore();
    addTearDown(store.dispose);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  Widget page({required ControlledNativePlayer player}) {
    return MaterialApp(
      home: MountedLibraryDetailPage(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: const MountedLibraryItem(
          rowKey: 'id:1',
          title: '普通作品标题',
          cover: '',
          category: '剧情',
          rawPlay: 'https://cdn.example/ok.m3u8',
          code: 'ABC-123',
        ),
        repository: FixtureRepository(),
        store: store,
        overlayStore: MountedOverlayStore(directoryResolver: () async => temp),
        codeMetaLoader:
            ({required dramaId, required title, required sourceId}) async =>
                null,
        stillsLoader: ({required code, client}) async => const [],
        playProbe: (_) async => true,
        playerFactory: () => player,
        // 注意：不注入 onPlay——走生产接线（页内嵌播）。
      ),
    );
  }

  testWidgets('点集：页内舞台起播、不推播放页', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final player = ControlledNativePlayer();
    await tester.pumpWidget(page(player: player));
    await _settle(tester);
    expect(find.byType(ActressInlinePlayer), findsNothing);
    expect(find.byKey(const ValueKey('mounted-stage')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mounted-episode-0')));
    await _settle(tester);

    // 播放落在本页舞台的内嵌播放器里，地址是仓储 resolve
    // 加工后的合成地址；没有推任何播放页路由。
    final inline = tester.widget<ActressInlinePlayer>(
      find.byType(ActressInlinePlayer),
    );
    expect(inline.url, 'https://example.test/synthetic.mp4');
    expect(find.byType(KernelPlayerPage), findsNothing);
    expect(find.byType(MountedLibraryDetailPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('舞台播放键：起第一条点播集、同样页内播', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final player = ControlledNativePlayer();
    await tester.pumpWidget(page(player: player));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('mounted-stage-play')));
    await _settle(tester);

    expect(find.byType(ActressInlinePlayer), findsOneWidget);
    expect(find.byType(KernelPlayerPage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
