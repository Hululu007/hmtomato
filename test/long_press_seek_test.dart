import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/long_press_seek.dart';
import 'package:fqapp/widgets/player/long_press_seek_indicator.dart';

void main() {
  group('longPressSeekDirectionFor 半屏分工', () {
    test('左半屏快退、右半屏快进、中线归快进', () {
      expect(longPressSeekDirectionFor(10, 360),
          LongPressSeekDirection.rewind);
      expect(longPressSeekDirectionFor(179, 360),
          LongPressSeekDirection.rewind);
      expect(longPressSeekDirectionFor(180, 360),
          LongPressSeekDirection.forward);
      expect(longPressSeekDirectionFor(350, 360),
          LongPressSeekDirection.forward);
    });

    test('宽度未知按旧长按倍速（快进）', () {
      expect(longPressSeekDirectionFor(10, 0), LongPressSeekDirection.forward);
    });
  });

  group('longPressRewindStep 步长', () {
    test('短剧小步、长片大步、未知时长兜底', () {
      expect(longPressRewindStep(const Duration(seconds: 60)),
          const Duration(seconds: 2));
      expect(longPressRewindStep(const Duration(minutes: 2)),
          const Duration(seconds: 2));
      expect(longPressRewindStep(const Duration(hours: 2)),
          const Duration(seconds: 5));
      expect(longPressRewindStep(Duration.zero), const Duration(seconds: 3));
    });
  });

  group('LongPressRewinder', () {
    test('立即退第一步、持续退、累计已退、松手停', () async {
      final seeks = <Duration>[];
      final rewound = <Duration>[];
      final rewinder =
          LongPressRewinder(tickInterval: const Duration(milliseconds: 10));
      rewinder.start(
        position: const Duration(seconds: 60),
        duration: const Duration(minutes: 2),
        seek: seeks.add,
        onTick: rewound.add,
      );
      // 立即第一步：60 - 2 = 58。
      expect(seeks, [const Duration(seconds: 58)]);
      expect(rewound, [const Duration(seconds: 2)]);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(seeks.length, greaterThanOrEqualTo(3));
      expect(seeks.last, lessThan(seeks.first));
      rewinder.stop();
      final count = seeks.length;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(seeks.length, count);
      expect(rewinder.active, isFalse);
    });

    test('退到 0 夹住不再发 seek', () async {
      final seeks = <Duration>[];
      final rewinder =
          LongPressRewinder(tickInterval: const Duration(milliseconds: 10));
      rewinder.start(
        position: const Duration(seconds: 3),
        duration: const Duration(minutes: 2),
        seek: seeks.add,
      );
      await Future<void>.delayed(const Duration(milliseconds: 90));
      rewinder.stop();
      expect(seeks, [const Duration(seconds: 1), Duration.zero]);
      expect(rewinder.rewound, const Duration(seconds: 3));
    });
  });

  group('LongPressSeekIndicator 屏显', () {
    testWidgets('快退大图标+已退秒数挂左半屏', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                LongPressSeekIndicator(
                  state: LongPressSeekState(
                    direction: LongPressSeekDirection.rewind,
                    rewound: Duration(seconds: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.fast_rewind), findsOneWidget);
      expect(find.text('快退 -12s'), findsOneWidget);
      final center =
          tester.getCenter(find.byKey(const ValueKey('long-press-rewind')));
      expect(center.dx, lessThan(400));
    });

    testWidgets('快进大图标+倍速挂右半屏，文案可覆盖', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                LongPressSeekIndicator(
                  state: LongPressSeekState(
                    direction: LongPressSeekDirection.forward,
                    boostRate: 3,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.fast_forward), findsOneWidget);
      expect(find.text('3× 快进中'), findsOneWidget);
      final center =
          tester.getCenter(find.byKey(const ValueKey('long-press-forward')));
      expect(center.dx, greaterThan(400));
    });
  });
}
