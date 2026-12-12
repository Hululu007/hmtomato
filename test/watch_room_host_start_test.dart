import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/watch_room_page.dart';
import 'package:fqapp/services/episode_source_cache.dart';
import 'package:fqapp/watch_together/watch_room_session.dart';

/// 起播必失败的播放器平台：模拟真机地址被 CDN 拒、initialize 抛错。
class _FailingPlayerPlatform extends VideoPlayerPlatform {
  @override
  Future<int?> create(DataSource dataSource) async {
    throw PlatformException(code: 'VideoError', message: 'source rejected');
  }
}

/// 不碰真 broker 的假会话：连接结果可控，发送动作只计数。
class _FakeSession extends WatchRoomSession {
  _FakeSession({required super.isHost, this.connectOk = true})
    : super(roomId: '390144', nickname: '哈哈');

  final bool connectOk;
  int connectCalls = 0;
  int requestStateCalls = 0;
  int sendPlayCalls = 0;

  @override
  Future<bool> connect() async {
    connectCalls++;
    onConnectionChanged?.call(connectOk);
    return connectOk;
  }

  @override
  Future<void> leave() async {}

  @override
  void requestState() => requestStateCalls++;

  @override
  void sendPlay({
    required String url,
    required String title,
    required int positionMs,
    Map<String, String> headers = const <String, String>{},
    int? episodeIndex,
  }) => sendPlayCalls++;
}

Widget _room({
  required bool isHost,
  required _FakeSession session,
  required Future<EpisodeSource> Function(Chapter) resolver,
}) {
  return MaterialApp(
    home: WatchRoomPage(
      roomId: '390144',
      nickname: '哈哈',
      isHost: isHost,
      title: '第1集',
      eps: <Chapter>[Chapter(itemId: 'e1', title: '第1集', volumeName: '')],
      startIndex: 0,
      resolver: resolver,
      session: session,
    ),
  );
}

void main() {
  group('一起看：房主开播', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      VideoPlayerPlatform.instance = _FailingPlayerPlatform();
    });

    Future<void> pumpRoom(WidgetTester tester, Widget room) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(room);
    }

    testWidgets('房主起播失败不再卡「等待房主开播」，报错并给重新开播', (tester) async {
      final session = _FakeSession(isHost: true);
      var resolveCalls = 0;
      await pumpRoom(
        tester,
        _room(
          isHost: true,
          session: session,
          resolver: (_) async {
            resolveCalls++;
            // 测试环境没有播放器平台实现，initialize 必失败，
            // 正好模拟真机地址被 CDN 拒的起播失败。
            return EpisodeSource(
              'https://invalid.example.com/a.mp4',
              '',
              const [],
              null,
              const [],
              const {},
            );
          },
        ),
      );
      // 首试失败 -> 等 1 秒自动重取重试 -> 再失败出报错。
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.textContaining('开播失败').evaluate().isNotEmpty) break;
      }
      await tester.pump();

      expect(resolveCalls, greaterThanOrEqualTo(2), reason: '失败应自动重取一次');
      expect(find.text('等待房主开播…'), findsNothing);
      expect(find.textContaining('开播失败'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('watch-room-host-retry')),
        findsOneWidget,
      );
    });

    testWidgets('房主连不上房间服务器时诚实报错并给重新开播', (tester) async {
      final session = _FakeSession(isHost: true, connectOk: false);
      await pumpRoom(
        tester,
        _room(
          isHost: true,
          session: session,
          resolver: (_) async => EpisodeSource(
            'https://invalid.example.com/a.mp4',
            '',
            const [],
            null,
            const [],
            const {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('连不上房间服务器'), findsOneWidget);
      expect(find.text('等待房主开播…'), findsNothing);
      expect(
        find.byKey(const ValueKey('watch-room-host-retry')),
        findsOneWidget,
      );
    });

    testWidgets('客人没收到地址时仍是等待房主开播，并已向房主要状态', (tester) async {
      final session = _FakeSession(isHost: false);
      await pumpRoom(
        tester,
        _room(
          isHost: false,
          session: session,
          resolver: (_) async => EpisodeSource(
            'https://invalid.example.com/a.mp4',
            '',
            const [],
            null,
            const [],
            const {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('等待房主开播…'), findsOneWidget);
      expect(session.requestStateCalls, greaterThanOrEqualTo(1));
    });
  });
}
