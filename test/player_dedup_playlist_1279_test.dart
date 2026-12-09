import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/player_extras.dart';
import 'package:fqapp/services/player_preferences.dart';
import 'package:fqapp/services/playlist_store.dart';
import 'package:fqapp/services/playlist_sync.dart';
import 'package:fqapp/services/work_dedup.dart';

void main() {
  group('A-B 循环', () {
    test('设A设B后到B回跳A并计数', () {
      final loop = AbLoopController();
      expect(loop.setA(const Duration(seconds: 10)), isTrue);
      expect(loop.awaitingB, isTrue);
      expect(loop.setB(const Duration(seconds: 20)), isTrue);
      expect(loop.active, isTrue);
      expect(loop.onPosition(const Duration(seconds: 19)), isNull);
      expect(
        loop.onPosition(const Duration(seconds: 20)),
        const Duration(seconds: 10),
      );
      expect(loop.loopCount, 1);
      expect(
        loop.onPosition(const Duration(seconds: 25)),
        const Duration(seconds: 10),
      );
      expect(loop.loopCount, 2);
    });

    test('没设A不能设B，B不晚于A拒绝', () {
      final loop = AbLoopController();
      expect(loop.setB(const Duration(seconds: 20)), isFalse);
      loop.setA(const Duration(seconds: 10));
      expect(loop.setB(const Duration(seconds: 10)), isFalse);
      expect(loop.setB(const Duration(milliseconds: 10200)), isFalse);
      expect(loop.active, isFalse);
    });

    test('重设A使旧B作废，取消全清', () {
      final loop = AbLoopController()
        ..setA(const Duration(seconds: 10))
        ..setB(const Duration(seconds: 20));
      loop.setA(const Duration(seconds: 30));
      expect(loop.pointB, isNull);
      expect(loop.awaitingB, isTrue);
      loop.clear();
      expect(loop.pointA, isNull);
      expect(loop.label, '未设置');
      expect(loop.onPosition(const Duration(seconds: 99)), isNull);
    });
  });

  group('音量增益', () {
    test('档位收敛与dB换算', () {
      expect(VolumeGain.normalize(1.4), 1.5);
      expect(VolumeGain.normalize(99), 2.0);
      expect(VolumeGain.normalize(0), 1.0);
      expect(VolumeGain.normalize(double.nan), 1.0);
      expect(VolumeGain.gainDb(1), 0);
      expect(VolumeGain.gainDb(2), closeTo(6.02, 0.01));
      expect(VolumeGain.label(1.25), '125%');
    });

    test('档位落盘读回', () async {
      SharedPreferences.setMockInitialValues({});
      PlayerPreferences.resetVolumeGainForTest();
      await PlayerPreferences.setVolumeGain(1.5);
      PlayerPreferences.resetVolumeGainForTest();
      await PlayerPreferences.loadVolumeGain();
      expect(PlayerPreferences.volumeGain.value, 1.5);
    });
  });

  group('锐化掉帧保护', () {
    test('FPS<40持续2s降一档，冷却内不连降', () {
      final downgrades = <SharpenLevel>[];
      final guard = SharpenFrameGuard(onDowngrade: downgrades.add);
      expect(guard.addSample(30, 0), isFalse);
      expect(guard.addSample(30, 1000), isFalse);
      expect(guard.addSample(30, 2000), isTrue);
      expect(guard.level, SharpenLevel.medium);
      // 冷却 5s 内持续低帧不连降。
      expect(guard.addSample(20, 3000), isFalse);
      expect(guard.addSample(20, 6000), isFalse);
      // 冷却过后重新计时满 2s 再降。
      expect(guard.addSample(20, 7000), isFalse);
      expect(guard.addSample(20, 9000), isTrue);
      expect(guard.level, SharpenLevel.low);
      expect(downgrades, [SharpenLevel.medium, SharpenLevel.low]);
    });

    test('FPS回升清零持续计时', () {
      final guard = SharpenFrameGuard();
      guard.addSample(30, 0);
      guard.addSample(60, 1500);
      expect(guard.addSample(30, 2000), isFalse);
      expect(guard.addSample(30, 3999), isFalse);
      expect(guard.addSample(30, 4000), isTrue);
    });

    test('降到关不再回调，手动改档清计时', () {
      final guard = SharpenFrameGuard(initial: SharpenLevel.low);
      guard.addSample(10, 0);
      expect(guard.addSample(10, 2000), isTrue);
      expect(guard.level, SharpenLevel.off);
      expect(guard.addSample(10, 99999), isFalse);
      guard.setLevel(SharpenLevel.high);
      expect(guard.level, SharpenLevel.high);
    });
  });

  group('关键帧预览', () {
    test('无数据不显，超容差不显错帧', () {
      expect(const KeyframePreview.empty().hasData, isFalse);
      expect(
        const KeyframePreview.empty().nearest(const Duration(seconds: 5)),
        isNull,
      );
      final preview = KeyframePreview.fromRaw([
        {'positionMs': 0, 'url': 'https://x/0.jpg'},
        {'seconds': 10, 'image': 'https://x/10.jpg'},
        {'seconds': 20, 'url': ''},
        {'bogus': true},
        'junk',
      ]);
      expect(preview.ticks.length, 2);
      expect(
        preview.nearest(const Duration(seconds: 12))!.imageUrl,
        'https://x/10.jpg',
      );
      expect(preview.nearest(const Duration(seconds: 60)), isNull);
    });
  });

  group('无码去重合并', () {
    WorkRecord w({
      required String id,
      required String code,
      String title = '某片标题示例',
      String cover = '',
      String studio = '厂牌A',
      int? duration = 120,
      List<String> actresses = const ['女优甲'],
      List<String> tags = const [],
      String date = '',
      String synopsis = '',
    }) => WorkRecord(
      id: id,
      code: code,
      title: title,
      coverUrl: cover,
      studio: studio,
      durationMinutes: duration,
      actresses: actresses,
      tags: tags,
      releaseDate: date,
      synopsis: synopsis,
    );

    test('连字符/下划线/无分隔归一同键', () {
      expect(normalizeWorkCode('123456-789'), '123456789');
      expect(normalizeWorkCode('123456_789'), '123456789');
      expect(normalizeWorkCode('abc-123'), 'ABC123');
      expect(extractWorkCode('[123456_789] 标题'), '123456_789');
      expect(extractWorkCode('ABC-123 标题'), 'ABC-123');
      expect(extractWorkCode('没有番号'), '');
    });

    test('四重校验全过才判同片', () {
      final a = w(id: 'a', code: '123456-789');
      expect(
        checkSameWork(a, w(id: 'b', code: '123456_789')).isSameWork,
        isTrue,
      );
      // 厂牌冲突
      expect(
        checkSameWork(
          a,
          w(id: 'b', code: '123456_789', studio: '厂牌B'),
        ).studioOk,
        isFalse,
      );
      // 时长差 >3min
      expect(
        checkSameWork(
          a,
          w(id: 'b', code: '123456_789', duration: 130),
        ).durationOk,
        isFalse,
      );
      expect(
        checkSameWork(
          a,
          w(id: 'b', code: '123456_789', duration: 123),
        ).durationOk,
        isTrue,
      );
      // 女优无交集
      expect(
        checkSameWork(
          a,
          w(id: 'b', code: '123456_789', actresses: ['女优乙']),
        ).actressOk,
        isFalse,
      );
      // 标题完全不同
      expect(
        checkSameWork(
          a,
          w(id: 'b', code: '123456_789', title: 'zzzz qqqq xxxx'),
        ).titleOk,
        isFalse,
      );
      // 番号不同
      expect(
        checkSameWork(a, w(id: 'b', code: '654321-111')).sameCode,
        isFalse,
      );
    });

    test('资料缺失不判死', () {
      final a = w(id: 'a', code: '123456-789');
      final sparse = const WorkRecord(id: 'b', code: '123456_789');
      expect(checkSameWork(a, sparse).isSameWork, isTrue);
    });

    test('五项加权评分与保留更完整条', () {
      final sparse = w(id: 'sparse', code: '123456-789');
      final rich = w(
        id: 'rich',
        code: '123456_789',
        cover: 'https://x/c.jpg',
        tags: ['标签1'],
        date: '2026-01-01',
        synopsis: '简介' * 40,
      );
      expect(completenessScore(rich), greaterThan(completenessScore(sparse)));
      expect(completenessScore(rich), 100);
      final result = dedupeWorks([sparse, rich]);
      expect(result.kept.length, 1);
      expect(result.kept.single.id, 'rich');
      expect(result.mergedIds, ['sparse']);
    });

    test('合并补缺字段、女优标签并集，撞车不同片不误杀', () {
      final a = w(id: 'a', code: '123456-789', cover: 'https://x/a.jpg');
      final b = w(
        id: 'b',
        code: '123456_789',
        actresses: ['女优甲', '女优丙'],
        tags: ['标签X'],
      );
      final clash = w(
        id: 'clash',
        code: '123456789',
        studio: '另一厂牌',
        duration: 60,
        actresses: ['女优丁'],
        title: '完全不同的另一部片子',
      );
      final result = dedupeWorks([a, b, clash]);
      expect(result.kept.length, 2);
      final kept = result.kept.first;
      expect(kept.coverUrl, 'https://x/a.jpg');
      expect(kept.actresses, containsAll(['女优甲', '女优丙']));
      expect(kept.tags, ['标签X']);
      expect(result.mergedIds, ['b']);
    });
  });

  group('片单分类 CRUD', () {
    test('建/重名不建副本/改名/加删条/移动/删分类', () {
      final lib = PlaylistLibrary();
      final c1 = lib.createCategory('想看', id: 'c1');
      expect(lib.createCategory('想看').id, 'c1');
      final c2 = lib.createCategory('已看', id: 'c2');
      expect(
        lib.addItem('c1', const PlaylistItem(id: 'i1', title: '片1')),
        isTrue,
      );
      expect(
        lib.addItem('c1', const PlaylistItem(id: 'i1', title: '片1')),
        isFalse,
      );
      expect(lib.renameCategory('c1', '待看'), isTrue);
      expect(lib.moveItem('c1', 'c2', 'i1'), isTrue);
      expect(c1.items, isEmpty);
      expect(c2.items.single.id, 'i1');
      expect(lib.removeItem('c2', 'i1'), isTrue);
      expect(lib.deleteCategory('c2'), isTrue);
      expect(lib.categories.length, 1);
    });

    test('JSON 编解码往返 + 落盘', () async {
      final lib = PlaylistLibrary()
        ..createCategory('想看', id: 'c1')
        ..addItem(
          'c1',
          const PlaylistItem(id: 'i1', title: '片1', code: 'ABC-123'),
        );
      final restored = PlaylistLibrary.decode(lib.encode());
      expect(restored.categories.single.name, '想看');
      expect(restored.categories.single.items.single.code, 'ABC-123');

      SharedPreferences.setMockInitialValues({});
      PlaylistStore.resetForTest();
      final loaded = await PlaylistStore.load();
      loaded.createCategory('收藏', id: 'fav');
      await PlaylistStore.save();
      PlaylistStore.resetForTest();
      final reloaded = await PlaylistStore.load();
      expect(reloaded.byId('fav')?.name, '收藏');
    });
  });

  group('片单增量同步', () {
    PlaylistItem item(String id) => PlaylistItem(id: id, title: '片$id');

    test('签名判变：无变化只取第1页，有变化翻全部页只增不减', () async {
      final category = PlaylistCategory(
        id: 'r1',
        name: '站点片单',
        remoteKey: 'site:list1',
        items: [item('old')],
      );
      var fetches = 0;
      Future<PlaylistPage> fetch(int page) async {
        fetches++;
        return PlaylistPage(
          items: [item('p${page}a'), item('p${page}b')],
          totalPages: 3,
        );
      }

      final engine = PlaylistSyncEngine(sleeper: (_) async {});
      final first = await engine.sync(category, fetch);
      expect(first.signatureChanged, isTrue);
      expect(first.pagesFetched, 3);
      expect(first.added, 6);
      // 只增不减：远端没有的 old 还在。
      expect(category.items.map((i) => i.id), contains('old'));

      fetches = 0;
      final second = await engine.sync(category, fetch);
      expect(second.signatureChanged, isFalse);
      expect(second.pagesFetched, 1);
      expect(second.added, 0);
      expect(fetches, 1);
    });

    test('并发上限4', () async {
      final category = PlaylistCategory(
        id: 'r2',
        name: 'x',
        remoteKey: 'site:list2',
      );
      var inFlight = 0;
      var maxInFlight = 0;
      Future<PlaylistPage> fetch(int page) async {
        inFlight++;
        maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        inFlight--;
        return PlaylistPage(items: [item('p$page')], totalPages: 9);
      }

      final engine = PlaylistSyncEngine(sleeper: (_) async {});
      final result = await engine.sync(category, fetch);
      expect(result.added, 9);
      expect(maxInFlight, lessThanOrEqualTo(4));
      expect(maxInFlight, greaterThan(1));
    });

    test('429降速串行重试，条目不丢', () async {
      final category = PlaylistCategory(
        id: 'r3',
        name: 'x',
        remoteKey: 'site:list3',
      );
      final attempts = <int, int>{};
      var sleeps = 0;
      Future<PlaylistPage> fetch(int page) async {
        attempts[page] = (attempts[page] ?? 0) + 1;
        if (page >= 2 && attempts[page] == 1) {
          throw const PlaylistFetchException(429);
        }
        return PlaylistPage(items: [item('p$page')], totalPages: 5);
      }

      final engine = PlaylistSyncEngine(
        sleeper: (_) async {
          sleeps++;
        },
      );
      final result = await engine.sync(category, fetch);
      expect(result.downgradedToSerial, isTrue);
      expect(result.added, 5);
      expect(category.items.length, 5);
      expect(sleeps, greaterThan(0));
    });

    test('403持续限流抛错，已加条保留', () async {
      final category = PlaylistCategory(
        id: 'r4',
        name: 'x',
        remoteKey: 'site:list4',
      );
      Future<PlaylistPage> fetch(int page) async {
        if (page == 1) {
          return PlaylistPage(items: [item('p1')], totalPages: 2);
        }
        throw const PlaylistFetchException(403);
      }

      final engine = PlaylistSyncEngine(sleeper: (_) async {});
      await expectLater(
        engine.sync(category, fetch),
        throwsA(isA<PlaylistFetchException>()),
      );
      expect(category.items.map((i) => i.id), contains('p1'));
    });

    test('签名稳定且对条目/总页数敏感', () {
      final a = playlistPageSignature([item('1'), item('2')], 3);
      expect(a, playlistPageSignature([item('1'), item('2')], 3));
      expect(a, isNot(playlistPageSignature([item('1'), item('3')], 3)));
      expect(a, isNot(playlistPageSignature([item('1'), item('2')], 4)));
    });
  });
}
