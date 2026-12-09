/// 播放器小件（Momomo79 新学批4，只取行为逻辑自写）：
/// A-B 区间循环、音量增益档位、锐化掉帧保护监测、进度条关键帧预览数据。
///
/// 本文件只放纯逻辑（无 Flutter 依赖），接线在控制层
/// （video_player_chrome / player_embed_menu）与原生通道
/// （NativePlayer.setVolumeGain → LoudnessEnhancer）。
library;

import 'dart:math' as math;

// ---------------------------------------------------------------- A-B 循环

/// A-B 区间循环状态机。
///
/// 语义：先设 A 再设 B（B 必须晚于 A 至少 [minGap]）；区间成立后
/// 播放位置到达/越过 B 时回跳 A。设 A 时若已有 B 且 B 不再晚于新 A，
/// 旧 B 作废（等用户重设），不静默改区间。取消一律全清。
class AbLoopController {
  AbLoopController({this.minGap = const Duration(milliseconds: 500)});

  /// A、B 之间允许的最小间隔，防误触设出零长区间来回跳。
  final Duration minGap;

  Duration? _a;
  Duration? _b;
  int _loopCount = 0;

  Duration? get pointA => _a;
  Duration? get pointB => _b;

  /// 已完成的回跳次数（界面可显「已循环 n 次」）。
  int get loopCount => _loopCount;

  /// 区间是否成立（A、B 都已设且 B>A）。
  bool get active => _a != null && _b != null;

  /// 只设了 A、等设 B。
  bool get awaitingB => _a != null && _b == null;

  /// 设 A 点。返回 false = 位置非法（负数），状态不变。
  bool setA(Duration position) {
    if (position < Duration.zero) return false;
    _a = position;
    if (_b != null && _b! - position < minGap) _b = null;
    return true;
  }

  /// 设 B 点。没先设 A、或 B 不晚于 A+[minGap] 时返回 false，状态不变。
  bool setB(Duration position) {
    final a = _a;
    if (a == null) return false;
    if (position - a < minGap) return false;
    _b = position;
    return true;
  }

  /// 取消循环，A/B 全清、计数归零。
  void clear() {
    _a = null;
    _b = null;
    _loopCount = 0;
  }

  /// 喂入当前播放位置：到达/越过 B 时返回应回跳的 A 并计一次循环，
  /// 其余情况返回 null。位置恰在 B 之前（容差内）不提前跳，
  /// 避免把 B 前最后一帧吞掉。
  Duration? onPosition(Duration position) {
    final a = _a;
    final b = _b;
    if (a == null || b == null) return null;
    if (position < b) return null;
    _loopCount++;
    return a;
  }

  /// 界面文案：未设 / 等 B / 区间。
  String get label {
    String fmt(Duration d) {
      final s = d.inSeconds;
      final m = s ~/ 60;
      final r = (s % 60).toString().padLeft(2, '0');
      return '$m:$r';
    }

    final a = _a;
    final b = _b;
    if (a == null) return '未设置';
    if (b == null) return 'A ${fmt(a)} · 待设 B';
    return 'A ${fmt(a)} → B ${fmt(b)}';
  }
}

// ---------------------------------------------------------------- 音量增益

/// 音量增益档位（超 100%）：ExoPlayer 的 volume 上限是 1.0（unity），
/// 超出部分靠原生 LoudnessEnhancer 按 dB 放大（见 NativePlayerPlugin
/// 的 setVolumeGain）。内核/设备不支持时原生回 false，界面须如实
/// 提示「本机不支持」，不能假装已放大。
class VolumeGain {
  const VolumeGain._();

  /// 可选档位（倍率）：100% 为不增益。
  static const List<double> levels = [1.0, 1.25, 1.5, 2.0];

  static const double maxGain = 2.0;

  /// 把任意存档/输入值收敛到最近档位；非法值回 1.0。
  static double normalize(double value) {
    if (!value.isFinite || value <= 0) return 1.0;
    return levels.reduce(
      (best, c) => (c - value).abs() < (best - value).abs() ? c : best,
    );
  }

  /// 倍率 → dB（LoudnessEnhancer 的 setTargetGain 单位是 mB，
  /// 原生侧乘 100）。1.0→0dB，2.0→约 +6.02dB。
  static double gainDb(double gain) {
    if (!gain.isFinite || gain <= 0) return 0;
    return 20 * (math.log(gain) / math.ln10);
  }

  static String label(double gain) => '${(normalize(gain) * 100).round()}%';
}

// ------------------------------------------------------------ 锐化掉帧保护

/// 画面锐化档位（高→低）。壳现无锐化开关：本枚举是降档回调的
/// 目标形态，将来锐化开关落壳时直接消费；在此之前监测逻辑独立
/// 可测、回调可接日志/提示，不编造已生效的画质变化。
enum SharpenLevel {
  high('高'),
  medium('中'),
  low('低'),
  off('关');

  const SharpenLevel(this.label);
  final String label;

  /// 下一档（已关则保持关）。
  SharpenLevel get downgraded =>
      index + 1 < values.length ? values[index + 1] : off;
}

/// 锐化掉帧保护：FPS 持续低于阈值（默认 <40 持续 2s）自动降一档。
///
/// 喂样本带时间戳（单调时钟毫秒），不依赖 Timer，单测可确定性驱动。
/// 降档后进入冷却（默认 5s）再重新计时，避免连环降档；FPS 回升到
/// 阈值以上即清零持续计时。已降到关不再回调。
class SharpenFrameGuard {
  SharpenFrameGuard({
    this.fpsThreshold = 40,
    this.sustainMs = 2000,
    this.cooldownMs = 5000,
    SharpenLevel initial = SharpenLevel.high,
    this.onDowngrade,
  }) : _level = initial;

  final double fpsThreshold;
  final int sustainMs;
  final int cooldownMs;

  /// 降档回调（新档位）。无锐化开关时宿主可只记日志/提示用户。
  final void Function(SharpenLevel level)? onDowngrade;

  SharpenLevel _level;
  int? _belowSinceMs;
  int _cooldownUntilMs = 0;

  SharpenLevel get level => _level;

  /// 用户手动改档：同步状态并清计时（手动选择优先于自动保护）。
  void setLevel(SharpenLevel level) {
    _level = level;
    _belowSinceMs = null;
  }

  /// 喂一个 FPS 样本。[nowMs] 为单调时钟毫秒。
  /// 返回本次是否发生了降档。
  bool addSample(double fps, int nowMs) {
    if (_level == SharpenLevel.off) return false;
    if (!fps.isFinite || fps < 0) return false;
    if (fps >= fpsThreshold) {
      _belowSinceMs = null;
      return false;
    }
    if (nowMs < _cooldownUntilMs) return false;
    final since = _belowSinceMs ??= nowMs;
    if (nowMs - since < sustainMs) return false;
    _level = _level.downgraded;
    _belowSinceMs = null;
    _cooldownUntilMs = nowMs + cooldownMs;
    onDowngrade?.call(_level);
    return true;
  }

  void reset({SharpenLevel initial = SharpenLevel.high}) {
    _level = initial;
    _belowSinceMs = null;
    _cooldownUntilMs = 0;
  }
}

// ---------------------------------------------------------- 关键帧预览数据

/// 进度条关键帧刻度：一帧抽帧图对应一个时间点。
/// 数据只能来自站点/流自带的抽帧刻度（如 whos.tv 类 storyboard），
/// 没有数据时整组为空、界面不显预览图，绝不拿封面冒充。
class KeyframeTick {
  const KeyframeTick({required this.position, required this.imageUrl});

  final Duration position;
  final String imageUrl;
}

/// 关键帧刻度表：按位置排序、二分找最近帧。
class KeyframePreview {
  KeyframePreview(List<KeyframeTick> ticks)
    : ticks = List.unmodifiable(
        [...ticks.where((t) => t.imageUrl.isNotEmpty)]
          ..sort((a, b) => a.position.compareTo(b.position)),
      );

  const KeyframePreview.empty() : ticks = const [];

  final List<KeyframeTick> ticks;

  bool get hasData => ticks.isNotEmpty;

  /// 从站点给的原始列表解析：每项 {positionMs|seconds, url|image}。
  /// 认不出的项跳过，不编造。
  factory KeyframePreview.fromRaw(List<Object?> raw) {
    final out = <KeyframeTick>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final url = (entry['url'] ?? entry['image'] ?? entry['pic'])
          ?.toString()
          .trim();
      if (url == null || url.isEmpty) continue;
      final ms = entry['positionMs'] ?? entry['ms'];
      final sec = entry['seconds'] ?? entry['time'] ?? entry['position'];
      Duration? pos;
      if (ms is num) {
        pos = Duration(milliseconds: ms.round());
      } else if (sec is num) {
        pos = Duration(milliseconds: (sec * 1000).round());
      }
      if (pos == null || pos < Duration.zero) continue;
      out.add(KeyframeTick(position: pos, imageUrl: url));
    }
    return KeyframePreview(out);
  }

  /// 找与 [target] 最近的刻度；距离超过 [tolerance]（默认 15s，
  /// 抽帧间隔通常 5~10s）视为无对应帧返回 null，界面不显错帧。
  KeyframeTick? nearest(
    Duration target, {
    Duration tolerance = const Duration(seconds: 15),
  }) {
    if (ticks.isEmpty) return null;
    var lo = 0;
    var hi = ticks.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (ticks[mid].position < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var best = ticks[lo];
    if (lo > 0) {
      final prev = ticks[lo - 1];
      if ((target - prev.position).abs() < (best.position - target).abs()) {
        best = prev;
      }
    }
    if ((best.position - target).abs() > tolerance) return null;
    return best;
  }
}
