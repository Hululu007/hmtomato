// 后台补线服务验收（2026-12-05 用户三令）：
// - 单飞：同作品重复入队只搜一轮；全局并发有上限。
// - 成功：直链赢家落覆盖层、发提醒事件；py 赢家不落盘
//   退内存缓存；已提醒过的作品不再发事件。
// - 失败：不发事件；实证死的线（404）走覆盖层摘除、磁
//   力与活线保留、删线账有据；全未验实（超时）不删、
//   只记失败账。
// - watched：页面盯着时不发事件；页面销毁交还后发。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_models.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:fqapp/actress/mounted_line_refill.dart';
import 'package:fqapp/actress/actress_play.dart';

import 'actress_fixtures.dart';

ActressPlayCandidate candidate(String source, String url, {int probeMs = 100}) {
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

const _item = MountedLibraryItem(
  rowKey: 'id:1',
  title: 'MXGS-884 标题',
  cover: '',
  category: '无码',
  rawPlay:
      '正片\$https://v-proxy.imgcaches.cc/20260302/5ftSircf/index.m3u8'
      '#正片\$https://cdn.example/keep.m3u8'
      '#磁力1\$magnet:?xt=urn:btih:abcdef',
  code: 'MXGS-884',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late MountedOverlayStore overlayStore;

  setUp(() {
    temp = Directory.systemTemp.createTempSync();
    addTearDown(() => temp.deleteSync(recursive: true));
    overlayStore = MountedOverlayStore(directoryResolver: () async => temp);
  });

  MountedLineRefillService service({
    required MountedRefillCandidateProbe probe,
    MountedLineDeathProbe? deathProbe,
    int maxConcurrent = 2,
  }) {
    return MountedLineRefillService(
      overlayStore: overlayStore,
      candidateProbe: probe,
      deathProbe:
          deathProbe ??
          (_) async => const MountedLineDeathVerdict(
            MountedLineDeathKind.unconfirmed,
            '超时，没验实',
          ),
      repository: FixtureRepository(),
      maxConcurrent: maxConcurrent,
    );
  }

  Future<MountedRefillOutcome?> enqueue(
    MountedLineRefillService svc, {
    bool watched = false,
    String? failedUrl,
  }) {
    return svc.enqueue(
      mountPath: '/mnt/test.db',
      mountName: '测试库.db',
      item: _item,
      code: 'MXGS-884',
      failedUrl: failedUrl,
      watched: watched,
    );
  }

  test('单飞：同作品并发入队只搜一轮、回同一结果', () async {
    var calls = 0;
    final gate = Completer<List<ActressPlayCandidate>>();
    final svc = service(
      probe: (_, _) {
        calls++;
        return gate.future;
      },
    );
    final first = enqueue(svc);
    final second = enqueue(svc);
    expect(calls, 1);
    gate.complete([candidate('avdb', 'https://cdn.example/new.m3u8')]);
    final a = await first;
    final b = await second;
    expect(a?.success, isTrue);
    expect(b?.success, isTrue);
    expect(calls, 1);
  });

  test('并发上限：maxConcurrent=1 时第二部等第一部完', () async {
    final gates = <String, Completer<List<ActressPlayCandidate>>>{};
    final started = <String>[];
    final svc = service(
      maxConcurrent: 1,
      probe: (_, code) {
        started.add(code);
        return gates.putIfAbsent(code, () => Completer()).future;
      },
    );
    final first = svc.enqueue(
      mountPath: '/mnt/test.db',
      mountName: '测试库.db',
      item: _item,
      code: 'AAA-001',
    );
    final second = svc.enqueue(
      mountPath: '/mnt/test.db',
      mountName: '测试库.db',
      item: const MountedLibraryItem(
        rowKey: 'id:2',
        title: '另一部',
        cover: '',
        category: '',
        rawPlay: 'https://cdn.example/x.m3u8',
        code: 'BBB-002',
      ),
      code: 'BBB-002',
    );
    await Future<void>.delayed(Duration.zero);
    expect(started, ['AAA-001']);
    gates['AAA-001']!.complete([candidate('avdb', 'https://cdn.example/a.m3u8')]);
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(started, ['AAA-001', 'BBB-002']);
    gates['BBB-002']!.complete(const []);
    await second;
  });

  test('成功：直链赢家落覆盖层、发一次提醒事件、标记后不再发', () async {
    final svc = service(
      probe: (_, _) async => [
        candidate('avdb', 'https://cdn.example/new.m3u8', probeMs: 50),
        candidate('av123', 'https://cdn2.example/new2.m3u8', probeMs: 200),
      ],
    );
    final events = <MountedRefillOutcome>[];
    final sub = svc.completions.listen(events.add);
    addTearDown(sub.cancel);

    final outcome = await enqueue(svc);
    expect(outcome?.success, isTrue);
    expect(outcome?.persistedToOverlay, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    expect(events.single.code, 'MXGS-884');

    final saved = await overlayStore.read('/mnt/test.db', 'id:1');
    expect(saved?.playEpisodes?.single.url, 'https://cdn.example/new.m3u8');
    expect(saved?.refillNoticeDone, isFalse);

    await svc.markNoticeDone('/mnt/test.db', 'id:1');
    final marked = await overlayStore.read('/mnt/test.db', 'id:1');
    expect(marked?.refillNoticeDone, isTrue);

    // 同作品再补成：标记在，不再发事件。
    final again = await enqueue(svc);
    expect(again?.success, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
  });

  test('成功但赢家是 py 线：不落覆盖层、退内存缓存、不发错账', () async {
    final svc = service(
      probe: (_, _) async => [
        candidate('chaoliu', 'jpcode:MXGS-884', probeMs: 30),
      ],
    );
    final outcome = await enqueue(svc);
    expect(outcome?.success, isTrue);
    expect(outcome?.persistedToOverlay, isFalse);
    expect(
      svc.memoryLines[MountedOverlayStore.keyOf('/mnt/test.db', 'id:1')],
      isNotNull,
    );
    final saved = await overlayStore.read('/mnt/test.db', 'id:1');
    expect(saved?.playEpisodes, isNull);
  });

  test('失败删线：404 实证死的摘掉、磁力与未验实线保留、账有据', () async {
    final svc = service(
      probe: (_, _) async => const [],
      deathProbe: (url) async => url.contains('v-proxy')
          ? const MountedLineDeathVerdict(
              MountedLineDeathKind.confirmedDead,
              'HTTP 404',
            )
          : const MountedLineDeathVerdict(
              MountedLineDeathKind.unconfirmed,
              '超时，没验实',
            ),
    );
    final events = <MountedRefillOutcome>[];
    final sub = svc.completions.listen(events.add);
    addTearDown(sub.cancel);

    final outcome = await enqueue(
      svc,
      failedUrl: 'https://v-proxy.imgcaches.cc/20260302/5ftSircf/index.m3u8',
    );
    expect(outcome?.success, isFalse);
    expect(outcome?.removedLines, hasLength(1));
    expect(outcome?.removedLines.single.basis, 'HTTP 404');
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty, reason: '失败永不发提醒事件');

    final saved = await overlayStore.read('/mnt/test.db', 'id:1');
    final urls = saved!.playEpisodes!.map((e) => e.url).toList();
    expect(urls, [
      'https://cdn.example/keep.m3u8',
      'magnet:?xt=urn:btih:abcdef',
    ]);
    expect(saved.removedLines, hasLength(1));
    expect(
      saved.removedLines.single.url,
      'https://v-proxy.imgcaches.cc/20260302/5ftSircf/index.m3u8',
    );
    expect(saved.removedLines.single.basis, 'HTTP 404');
    expect(saved.lastRefillFailAtMs, greaterThan(0));
  });

  test('失败全未验实（超时）：不删任何线、只记失败账', () async {
    final svc = service(probe: (_, _) async => const []);
    final outcome = await enqueue(svc);
    expect(outcome?.success, isFalse);
    expect(outcome?.removedLines, isEmpty);
    final saved = await overlayStore.read('/mnt/test.db', 'id:1');
    expect(saved?.playEpisodes, isNull, reason: '没验实不许动线路列表');
    expect(saved?.removedLines, isEmpty);
    expect(saved?.lastRefillFailAtMs, greaterThan(0));
  });

  test('watched 页面盯着时不发事件；交还（页面销毁）后发', () async {
    final gate = Completer<List<ActressPlayCandidate>>();
    final svc = service(probe: (_, _) => gate.future);
    final events = <MountedRefillOutcome>[];
    final sub = svc.completions.listen(events.add);
    addTearDown(sub.cancel);

    final watchedRun = enqueue(svc, watched: true);
    gate.complete([candidate('avdb', 'https://cdn.example/new.m3u8')]);
    await watchedRun;
    await Future<void>.delayed(Duration.zero);
    expect(events, isEmpty);

    final gate2 = Completer<List<ActressPlayCandidate>>();
    final svc2 = service(probe: (_, _) => gate2.future);
    final events2 = <MountedRefillOutcome>[];
    final sub2 = svc2.completions.listen(events2.add);
    addTearDown(sub2.cancel);
    final run = enqueue(svc2, watched: true);
    svc2.unwatch('/mnt/test.db', 'id:1');
    gate2.complete([candidate('avdb', 'https://cdn.example/new.m3u8')]);
    await run;
    await Future<void>.delayed(Duration.zero);
    expect(events2, hasLength(1));
  });
}
