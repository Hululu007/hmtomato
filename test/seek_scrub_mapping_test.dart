import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/widgets/player/seek_scrub_mapping.dart';

void main() {
  group('swipeSeekTarget 横滑相对映射', () {
    test('起手位置不影响目标：右侧起手小拖只小步快进', () {
      // 旧口径按绝对位置映射，按在 90% 处一动就到结尾。
      final target = swipeSeekTarget(
        start: const Duration(minutes: 10),
        dx: 36, // 360 宽的 10%
        width: 360,
        duration: const Duration(hours: 2),
      );
      expect(target, const Duration(minutes: 10, seconds: 9));
    });

    test('整屏宽最多 ±90 秒', () {
      expect(
        swipeSeekTarget(
          start: const Duration(minutes: 10),
          dx: 360,
          width: 360,
          duration: const Duration(hours: 2),
        ),
        const Duration(minutes: 11, seconds: 30),
      );
      expect(
        swipeSeekTarget(
          start: const Duration(minutes: 10),
          dx: -360,
          width: 360,
          duration: const Duration(hours: 2),
        ),
        const Duration(minutes: 8, seconds: 30),
      );
    });

    test('短片整屏滑不超过半集，夹在片长内', () {
      expect(
        swipeSeekTarget(
          start: const Duration(seconds: 30),
          dx: 360,
          width: 360,
          duration: const Duration(seconds: 60),
        ),
        const Duration(seconds: 60),
      );
      expect(
        swipeSeekTarget(
          start: const Duration(seconds: 5),
          dx: -720,
          width: 360,
          duration: const Duration(seconds: 60),
        ),
        Duration.zero,
      );
    });

    test('宽度或时长无效时停在原地', () {
      expect(
        swipeSeekTarget(
          start: const Duration(seconds: 5),
          dx: 100,
          width: 0,
          duration: const Duration(minutes: 1),
        ),
        const Duration(seconds: 5),
      );
    });
  });

  group('seekBarDragValue 进度条相对拖动', () {
    test('条上 1:1 相对拖动', () {
      expect(
        seekBarDragValue(origin: 0.5, dx: 36, width: 360),
        closeTo(0.6, 1e-9),
      );
    });

    test('手指离条越远增益越小', () {
      final near = seekBarDragValue(origin: 0.5, dx: 180, width: 360, dy: 0);
      final far = seekBarDragValue(origin: 0.5, dx: 180, width: 360, dy: 184);
      expect(near, closeTo(1.0, 1e-9));
      expect(far, closeTo(0.54, 1e-9));
    });

    test('夹在 0..1', () {
      expect(seekBarDragValue(origin: 0.9, dx: 720, width: 360), 1.0);
      expect(seekBarDragValue(origin: 0.1, dx: -720, width: 360), 0.0);
    });
  });
}
