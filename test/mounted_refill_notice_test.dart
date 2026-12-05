// 补好提醒浮层 + 详情页后台补线验收（2026-12-05 三令）：
// - 补成 → 顶部浮层出现（文案含作品名）、2 秒自动消失、
//   消失前点它直达详情页；
// - 多部同时补成合并成一张（「已补好 N 部」）；
// - 补线失败 → 无浮层；已提醒过的作品再补成 → 无浮层；
// - 详情页：死线起播报错 → 失败面立即中文呈现（无英文
//   异常原文）+ 状态行说已转后台补线；退出页面后补线照
//   跑、落覆盖层；重开同作品直接用新线起播；
// - who's 老域名线路区有续命提示、入口可达。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_inline_player.dart';
import 'package:fqapp/actress/actress_play.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/actress/mounted_library_detail_page.dart';
import 'package:fqapp/actress/mounted_line_refill.dart';
import 'package:fqapp/widgets/mounted_refill_notice_presenter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'actress_fixtures.dart';
import 'support/controlled_player.dart';

Future<void> _settle(WidgetTester tester, [int rounds = 30]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
}

ActressPlayCandidate _candidate(String source, String url, {int probeMs = 60}) {
  return ActressPlayCandidate(
    detail: DramaDetail(
      Drama(id: 'detail-$source', source: source, title: '补线作品'),
      [
        Episode({'id': url, 'title': '正片', 'direct': true}, 1),
      ],
    ),
    episodeIndex: 0,
    probeMs: probeMs,
  );
}

const _deadItem = MountedLibraryItem(
  rowKey: 'id:1',
  title: 'MXGS-884 无码流出',
  cover: '',
  category: '在线看 · 无码',
  rawPlay: 'https://v-proxy.imgcaches.cc/20260302/5ftSircf/index.m3u8',
  code: 'MXGS-884',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late MountedOverlayStore overlayStore;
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
    overlayStore = MountedOverlayStore(directoryResolver: () async => temp);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
  });

  MountedLineRefillService fakeService(
    Future<List<ActressPlayCandidate>> Function(String code) probe,
  ) {
    return MountedLineRefillService(
      overlayStore: overlayStore,
      candidateProbe: (_, code) => probe(code),
      deathProbe: (_) async => const MountedLineDeathVerdict(
        MountedLineDeathKind.unconfirmed,
        '超时，没验实',
      ),
      repository: FixtureRepository(),
    );
  }

  // —— 呈现器 ——

  Future<GlobalKey<NavigatorState>> pumpHost(
    WidgetTester tester,
    MountedLineRefillService svc,
    MountedRefillNoticePresenter presenter,
  ) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: const Scaffold(body: Center(child: Text('首页占位'))),
      ),
    );
    presenter.bind(
      key,
      service: svc,
      detailBuilder: (outcome) => Scaffold(
        key: const ValueKey('refill-detail-stub'),
        appBar: AppBar(title: Text('详情:${outcome.item.title}')),
      ),
    );
    return key;
  }

  testWidgets('补成：浮层出现含作品名、2 秒自动消失', (tester) async {
    final svc = fakeService(
      (_) async => [_candidate('avdb', 'https://cdn.example/new.m3u8')],
    );
    final presenter = MountedRefillNoticePresenter.testInstance();
    await pumpHost(tester, svc, presenter);
    await tester.runAsync(
      () => svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: _deadItem,
        code: 'MXGS-884',
      ),
    );
    await _settle(tester);
    final notice = find.byKey(const ValueKey('mounted-refill-notice'));
    expect(notice, findsOneWidget);
    expect(find.textContaining('MXGS-884 无码流出'), findsOneWidget);
    expect(find.textContaining('点这里直接播'), findsOneWidget);
    // 2 秒到期自动消失（真实等 2.3s＋假时钟推 3s，两边
    // 计时器无论落在哪个时钟区都覆盖）。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2300)),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(notice, findsNothing);
  });

  testWidgets('浮层点击：直达该作品详情页', (tester) async {
    final svc = fakeService(
      (_) async => [_candidate('avdb', 'https://cdn.example/new.m3u8')],
    );
    final presenter = MountedRefillNoticePresenter.testInstance();
    await pumpHost(tester, svc, presenter);
    await tester.runAsync(
      () => svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: _deadItem,
        code: 'MXGS-884',
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('mounted-refill-notice')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('refill-detail-stub')), findsOneWidget);
  });

  testWidgets('多部同时补成：合并成一张、写明部数', (tester) async {
    final svc = fakeService(
      (code) async => [_candidate('avdb', 'https://cdn.example/$code.m3u8')],
    );
    final presenter = MountedRefillNoticePresenter.testInstance();
    await pumpHost(tester, svc, presenter);
    // 两部在同一次真异步里并发入队（服务并发 2），完成事
    // 件落在同一合并窗里。
    await tester.runAsync(() async {
      final first = svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: _deadItem,
        code: 'MXGS-884',
      );
      final second = svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: const MountedLibraryItem(
          rowKey: 'id:2',
          title: '第二部作品',
          cover: '',
          category: '',
          rawPlay: 'https://cdn.example/dead2.m3u8',
          code: 'ABC-002',
        ),
        code: 'ABC-002',
      );
      await Future.wait([first, second]);
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('mounted-refill-notice')), findsOneWidget);
    expect(find.textContaining('已补好 2 部'), findsOneWidget);
    // 合并卡同口径：2 秒到期自动消失（顺带清掉挂起计时器）。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2300)),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byKey(const ValueKey('mounted-refill-notice')), findsNothing);
  });

  testWidgets('补线失败：不弹浮层', (tester) async {
    final svc = fakeService((_) async => const []);
    final presenter = MountedRefillNoticePresenter.testInstance();
    await pumpHost(tester, svc, presenter);
    await tester.runAsync(
      () => svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: _deadItem,
        code: 'MXGS-884',
      ),
    );
    await _settle(tester);
    expect(find.byKey(const ValueKey('mounted-refill-notice')), findsNothing);
  });

  testWidgets('已提醒过的作品再补成：不弹浮层', (tester) async {
    await tester.runAsync(
      () => overlayStore.write(
        '/mnt/test.db',
        'id:1',
        const MountedRowOverlay(refillNoticeDone: true),
      ),
    );
    final svc = fakeService(
      (_) async => [_candidate('avdb', 'https://cdn.example/new.m3u8')],
    );
    final presenter = MountedRefillNoticePresenter.testInstance();
    await pumpHost(tester, svc, presenter);
    await tester.runAsync(
      () => svc.enqueue(
        mountPath: '/mnt/test.db',
        mountName: '测试库.db',
        item: _deadItem,
        code: 'MXGS-884',
      ),
    );
    await _settle(tester);
    expect(find.byKey(const ValueKey('mounted-refill-notice')), findsNothing);
  });

  // —— 详情页后台化主流程 ——

  testWidgets('死线报错→转后台→退出页面照跑→重开直接用新线', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final gate = Completer<List<ActressPlayCandidate>>();
    final svc = fakeService((_) => gate.future);
    final player = ControlledNativePlayer();
    var dbManageOpened = 0;

    Widget page() => MaterialApp(
      home: MountedLibraryDetailPage(
        mountPath: '/mnt/test.db',
        mountName: 'AV资源总库.db',
        item: _deadItem,
        repository: FixtureRepository(),
        store: store,
        overlayStore: overlayStore,
        refillService: svc,
        codeMetaLoader:
            ({required dramaId, required title, required sourceId}) async =>
                null,
        stillsLoader: ({required code, client}) async => const [],
        // 探活验不出（连接级死线，与真机同形态）：照常播原线。
        playProbe: (_) async => null,
        playerFactory: () => player,
        onOpenDbManage: () => dbManageOpened++,
      ),
    );

    await tester.pumpWidget(page());
    await _settle(tester);

    // 老域名续命提示在位、入口可达。
    expect(find.byKey(const ValueKey('mounted-dead-domain-hint')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mounted-dead-domain-action')));
    await _settle(tester);
    expect(dbManageOpened, 1);

    // 点集起播 → 播放器真报错（推一个原生异常进错误流）。
    await tester.tap(find.byKey(const ValueKey('mounted-episode-0')));
    await _settle(tester);
    expect(find.byType(ActressInlinePlayer), findsOneWidget);
    player.errors.add(StateError('NativePlaybackException: Playback failed'));
    await _settle(tester);

    // 失败面立即呈现且全中文：无英文异常原文。
    expect(find.textContaining('NativePlaybackException'), findsNothing);
    expect(find.textContaining('播放失败：这条线路打不开'), findsOneWidget);
    // 状态行：已转后台补线（补线还被闸门挡着没回来）。
    expect(find.textContaining('正在后台按番号'), findsOneWidget);

    // 用户退出详情页：补线照跑、补好落覆盖层。
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    gate.complete([_candidate('avdb', 'https://cdn.example/new.m3u8')]);
    await _settle(tester);
    final saved = await tester.runAsync(
      () => overlayStore.read('/mnt/test.db', 'id:1'),
    );
    expect(saved?.playEpisodes?.single.url, 'https://cdn.example/new.m3u8');

    // 重开同作品：线路已是新线，点它直接页内起播。
    final player2 = ControlledNativePlayer();
    await tester.pumpWidget(
      MaterialApp(
        home: MountedLibraryDetailPage(
          mountPath: '/mnt/test.db',
          mountName: 'AV资源总库.db',
          item: _deadItem,
          repository: FixtureRepository(),
          store: store,
          overlayStore: overlayStore,
          refillService: svc,
          codeMetaLoader:
              ({required dramaId, required title, required sourceId}) async =>
                  null,
          stillsLoader: ({required code, client}) async => const [],
          playProbe: (_) async => true,
          playerFactory: () => player2,
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('avdb'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('mounted-episode-0')));
    await _settle(tester);
    final inline = tester.widget<ActressInlinePlayer>(
      find.byType(ActressInlinePlayer),
    );
    expect(inline.url, 'https://example.test/synthetic.mp4');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
