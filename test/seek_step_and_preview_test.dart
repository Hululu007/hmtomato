import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/player_menu_preferences.dart';
import 'package:fqapp/widgets/video_player_chrome.dart';

import 'support/fakes.dart';

/// 2026-12-08 用户令：
/// ① 「快进 10 不能快进太多」——定步默认从 10 s 收到 5 s，菜单里可改；
/// ② 「快进的时候显示预览帧数」——跳转/拖动时贴出目标时间与偏移。
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final view = binding.platformDispatcher.views.first;
    view.physicalSize = const Size(400, 888);
    view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({});
    PlayerMenuPreferences.resetForTest();
  });

  tearDown(() {
    PlayerMenuPreferences.resetForTest();
    final view = binding.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  test('定步步长默认 5 秒，可选的都收，乱传回默认', () async {
    expect(PlayerMenuPreferences.defaultSeekStep, 5);
    expect(PlayerMenuPreferences.seekStep.value, 5);

    await PlayerMenuPreferences.setSeekStep(15);
    expect(PlayerMenuPreferences.seekStep.value, 15);

    // 不在白名单里的值不收，回默认，不把播放器带进奇怪的步长。
    await PlayerMenuPreferences.setSeekStep(7);
    expect(PlayerMenuPreferences.seekStep.value, 5);
  });

  testWidgets('快进按新步长走，并贴出预览帧（目标时间 + 本次偏移）', (tester) async {
    final player = FakeNativePlayer()
      ..currentPosition = const Duration(seconds: 30);
    await tester.pumpWidget(_app(player));
    await tester.pumpAndSettle();

    // 默认步长 5 s：按钮文案与图标跟着走。
    expect(find.byTooltip('快进5秒'), findsOneWidget);
    expect(find.byTooltip('快退5秒'), findsOneWidget);

    await tester.tap(find.byTooltip('快进5秒'));
    await tester.pump();
    expect(player.calls, contains('seek:35'));

    // 预览帧浮层：目标 00:00:35 + 偏移 +5s。
    expect(find.byKey(const ValueKey('seek-preview')), findsOneWidget);
    expect(find.text('预览 00:00:35'), findsOneWidget);
    expect(find.byKey(const ValueKey('seek-preview-delta')), findsOneWidget);
    expect(find.text('+5s'), findsOneWidget);

    // 900ms 后自己收起，不赖在画面上。
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.byKey(const ValueKey('seek-preview')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await player.dispose();
  });

  testWidgets('改步长后按钮与跳转同步（15 秒）', (tester) async {
    final player = FakeNativePlayer()
      ..currentPosition = const Duration(seconds: 30);
    await PlayerMenuPreferences.setSeekStep(15);
    await tester.pumpWidget(_app(player));
    await tester.pumpAndSettle();

    expect(find.byTooltip('快进15秒'), findsOneWidget);
    await tester.tap(find.byTooltip('快进15秒'));
    await tester.pump();
    expect(player.calls, contains('seek:45'));
    expect(find.text('+15s'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await player.dispose();
  });

  testWidgets('进度条拖动时时实换帧并贴目标时间', (tester) async {
    final player = FakeNativePlayer();
    await tester.pumpWidget(_app(player));
    await tester.pumpAndSettle();

    final track = tester.getRect(find.byKey(const ValueKey('video-seek')));
    // 手动手势：先按下、再横移，检查「拖动中」的状态（dragFrom 一次做完
    // 抬起，浮层会被收尾清掉，验不到过程）。
    final gesture = await tester.startGesture(
      Offset(track.left + 6, track.center.dy),
    );
    await tester.pump();
    await gesture.moveBy(Offset(track.width * 0.4, 0));
    await tester.pump(const Duration(milliseconds: 30));

    // 拖动中就已经把播放器 seek 到拖到的那一帧（预览帧），不是松手才动。
    expect(player.calls.where((call) => call.startsWith('seek:')), isNotEmpty);
    expect(find.byKey(const ValueKey('seek-preview')), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    // 收尾（松手）后浮层收起。
    expect(find.byKey(const ValueKey('seek-preview')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await player.dispose();
  });
}

Widget _app(FakeNativePlayer player) => MaterialApp(
  home: Scaffold(
    body: StreamBuilder<bool>(
      stream: player.playingStream,
      initialData: player.playing,
      builder: (context, playing) => Stack(
        children: [
          const ColoredBox(color: Color(0xFF000000)),
          VideoPlayerChrome(
            child: const ColoredBox(color: Color(0xFF000000)),
            player: player,
            title: '',
            episodes: [
              Chapter(itemId: '1', title: '第一集', volumeName: ''),
              Chapter(itemId: '2', title: '第二集', volumeName: ''),
            ],
            currentIndex: 0,
            duration: player.duration,
            playing: playing.data!,
            onSelectEpisode: (_) async {},
            onError: (error) => throw error,
          ),
        ],
      ),
    ),
  ),
);
