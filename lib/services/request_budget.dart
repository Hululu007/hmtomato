import 'dart:async';

/// 情报类联网取数的请求预算（2026-12-09 Momomo79 新学批3，
/// 只取行为口径自写）：整轮总预算 6 秒、单次请求 4.5 秒、
/// JavBus 单次放宽到 8 秒（直连慢 + 年龄 Cookie 保活，见
/// favorite_enrich 的 JavBus 取数头）。
///
/// 口径：
/// - [run] 给一次请求套超时 = min(单次上限, 总预算剩余)；
///   JavBus 例外：单次上限 8 秒且不受总预算剩余截断（它
///   本来就比总预算长，截断等于没放宽），但整轮开始后
///   超过 8 秒仍截断，不无限等。
/// - 超时/失败一律回调用方给的兜底值，不抛错：情报补数
///   永远不挡开页。
/// - 时钟可注入，单测用假时钟验预算截断，不真等 6 秒。
class RequestBudget {
  RequestBudget({
    this.total = const Duration(seconds: 6),
    this.perRequest = const Duration(milliseconds: 4500),
    this.javbusRequest = const Duration(seconds: 8),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _startedAt = (clock ?? DateTime.now)();

  /// 整轮总预算。
  final Duration total;

  /// 普通单次请求上限。
  final Duration perRequest;

  /// JavBus 单次请求上限（例外放宽）。
  final Duration javbusRequest;

  final DateTime Function() _clock;
  final DateTime _startedAt;

  /// 已消耗时长（假时钟下由测试推进）。
  Duration get elapsed => _clock().difference(_startedAt);

  /// 总预算剩余；耗尽为零。
  Duration get remaining {
    final left = total - elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  bool get exhausted => remaining == Duration.zero;

  /// 本次请求实际可用的超时；[javbus] 时走放宽口径。
  /// 返回零 = 预算已耗尽，调用方不应再发请求。
  Duration allowance({bool javbus = false}) {
    if (javbus) {
      final left = javbusRequest - elapsed;
      if (left.isNegative) return Duration.zero;
      return left < javbusRequest ? left : javbusRequest;
    }
    final left = remaining;
    if (left == Duration.zero) return Duration.zero;
    return left < perRequest ? left : perRequest;
  }

  /// 在预算内跑一次取数：预算耗尽直接回 [fallback] 不发
  /// 请求；超时/抛错回 [fallback]。成功回真值。
  Future<T> run<T>(
    Future<T> Function() body, {
    required T fallback,
    bool javbus = false,
  }) async {
    final limit = allowance(javbus: javbus);
    if (limit == Duration.zero) return fallback;
    try {
      return await body().timeout(limit);
    } catch (_) {
      return fallback;
    }
  }
}
