import 'dart:async';

/// 长按快进/快退（用户 2026-12-09 令：屏幕上出现快进快退那种、长按才出现）。
///
/// 左半屏长按 = 快退，右半屏长按 = 快进（倍速播放）。短按、拖动进度条
/// 不走这里——只有长按识别器触发，松手/取消立即恢复并收起屏显。
enum LongPressSeekDirection { rewind, forward }

/// 按下点横坐标定方向：左半屏快退、右半屏（含中线）快进。
/// 宽度未知（<=0）时按快进处理，保持旧长按倍速行为。
LongPressSeekDirection longPressSeekDirectionFor(double dx, double width) {
  if (width <= 0) return LongPressSeekDirection.forward;
  return dx < width / 2
      ? LongPressSeekDirection.rewind
      : LongPressSeekDirection.forward;
}

/// 长按屏显状态。[rewound] 只在快退时累计（已退秒数取正）；
/// [boostRate] 只在快进时有值（当前倍速）。
class LongPressSeekState {
  const LongPressSeekState({
    required this.direction,
    this.rewound = Duration.zero,
    this.boostRate,
  });

  final LongPressSeekDirection direction;
  final Duration rewound;
  final double? boostRate;

  bool get isRewind => direction == LongPressSeekDirection.rewind;

  LongPressSeekState copyWith({Duration? rewound, double? boostRate}) =>
      LongPressSeekState(
        direction: direction,
        rewound: rewound ?? this.rewound,
        boostRate: boostRate ?? this.boostRate,
      );
}

/// 倍速文字：整数不带小数（2 而不是 2.0）。
String formatBoostRate(double rate) =>
    rate == rate.roundToDouble() ? '${rate.toInt()}' : '$rate';

/// 快退每步退多少：按总时长缩放，短剧小步、长片大步。
/// 每 [LongPressRewinder.tickInterval] 一步，约 4~10 倍速回退。
Duration longPressRewindStep(Duration duration) {
  if (duration <= Duration.zero) return const Duration(seconds: 3);
  final seconds = (duration.inSeconds / 60).clamp(2.0, 5.0);
  return Duration(milliseconds: (seconds * 1000).round());
}

/// 长按快退驱动：定时把目标位置往回退并 seek，累计已退时长供屏显。
///
/// 目标位置内部累计，不读播放器回声（seek 落地前位置还是旧的，
/// 读回声会把目标拽回去）。退到 0 后停发 seek，但保持激活态，
/// 松手由调用方 [stop]。
class LongPressRewinder {
  LongPressRewinder({this.tickInterval = const Duration(milliseconds: 500)});

  final Duration tickInterval;

  Timer? _timer;
  Duration _target = Duration.zero;
  Duration _start = Duration.zero;

  bool get active => _timer != null;

  /// 已退时长（正值）。
  Duration get rewound => _start - _target;

  /// 开始快退。[position] 为按下时位置，[duration] 定步长，
  /// [seek] 发一次 seek，[onTick] 在每次退步后回调（更新屏显）。
  /// 立即退第一步，不等第一个 tick——长按一成立屏显和画面就动。
  void start({
    required Duration position,
    required Duration duration,
    required void Function(Duration target) seek,
    void Function(Duration rewound)? onTick,
  }) {
    stop();
    _start = position < Duration.zero ? Duration.zero : position;
    _target = _start;
    final step = longPressRewindStep(duration);
    void tick() {
      if (_target <= Duration.zero) return;
      final next = _target - step;
      _target = next < Duration.zero ? Duration.zero : next;
      seek(_target);
      onTick?.call(rewound);
    }

    tick();
    _timer = Timer.periodic(tickInterval, (_) => tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
