// 站点库「一键检测」（2026-12-08 用户令）：
//
// 用户口径：「把检测放到站点列表弹窗左上角做一键检测按钮，启动不用
// 弹窗、后台静默检测、检测完弹报告，失败站点自动标记失效，有效站点
// 自动置顶」。
//
// 本文件只干三件事，UI 一律留给调用方：
// 1. [SiteDetectRecord] / [SiteDetectResults]：按 siteId 记最后一次
//    检测结果（状态 / 通过步数 / 说明 / 时间），落 SharedPreferences，
//    重启后站卡上的「失效」角标与置顶顺序还在。
// 2. [SiteDetectBatch.run]：后台静默批量扫——结构 / 可达 / 取样，
//    不跑播放、不扫风险规则（那是「源检测」页的深检口径，跑一轮
//    几十秒起，不适合一键扫全场），每站出结果立刻落盘并通知 UI 重画，
//    所以检测过程中站卡角标是一个个亮起来的。
// 3. [detectTargetsFor]：把站点库弹窗的站点 id 映射回登记表里的可检
//    行（内置 + 导入/自定义 + 网盘），映射不到的直接跳过（纯展示行
//    没有可测的东西）。
//
// 失败口径（用户定）：三步里通过 < 2 步 = 失效（与「源检测」页同一套
// 判定，见 source_detect.dart 头注），这类站打「失效」角标并沉底。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'source_detect.dart';
import 'source_registry.dart';

/// 一个站最后一次「一键检测」的结果。
class SiteDetectRecord {
  const SiteDetectRecord({
    required this.siteId,
    required this.name,
    required this.state,
    required this.passed,
    required this.total,
    required this.detail,
    required this.atMs,
  });

  factory SiteDetectRecord.fromOutcome(DetectOutcome outcome) =>
      SiteDetectRecord(
        siteId: outcome.siteId,
        name: outcome.name,
        state: outcome.state,
        passed: outcome.passed,
        total: outcome.total,
        detail: outcome.detail,
        atMs: DateTime.now().millisecondsSinceEpoch,
      );

  static SiteDetectRecord? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final rawState = json['state']?.toString() ?? '';
    return SiteDetectRecord(
      siteId: id,
      name: json['name']?.toString() ?? id,
      state: DetectState.values.firstWhere(
        (state) => state.name == rawState,
        orElse: () => DetectState.none,
      ),
      passed: (json['passed'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
      detail: json['detail']?.toString() ?? '',
      atMs: (json['at'] as num?)?.toInt() ?? 0,
    );
  }

  final String siteId;
  final String name;
  final DetectState state;
  final int passed;
  final int total;
  final String detail;
  final int atMs;

  /// 失效：三步里通过 < 2（与源检测页同一套判定）。
  bool get dead => state == DetectState.dead;

  /// 有效：可用于日常使用的站（可用 / 部分可用）。
  bool get usable => state == DetectState.ok || state == DetectState.part;

  Map<String, dynamic> toJson() => {
    'id': siteId,
    'name': name,
    'state': state.name,
    'passed': passed,
    'total': total,
    'detail': detail,
    'at': atMs,
  };
}

/// 一键检测结果表（按 siteId 记最后一次结果，落盘留存）。
class SiteDetectResults {
  SiteDetectResults._();

  static final SiteDetectResults instance = SiteDetectResults._();

  /// 测试用新实例（生产只用 [instance] 单例）。
  @visibleForTesting
  factory SiteDetectResults.testInstance() => SiteDetectResults._();

  static const String storageKey = 'site_detect_results_v1';

  /// 结果表变动（新增 / 清空）时 +1，UI 监听它重画角标与排序。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 是否有一轮一键检测正在跑（按钮转圈、防重入）。
  final ValueNotifier<bool> running = ValueNotifier<bool>(false);

  /// 进度：已完成 / 总数 / 当前站名。
  final ValueNotifier<({int done, int total, String name})> progress =
      ValueNotifier<({int done, int total, String name})>((
        done: 0,
        total: 0,
        name: '',
      ));

  final Map<String, SiteDetectRecord> _records = {};

  bool _loaded = false;
  Future<void>? _loading;

  /// 同步读：不阻塞 UI，没加载过就按「没结果」处理（加载完会
  /// revision+1 触发重画）。
  SiteDetectRecord? recordOf(String siteId) => _records[siteId];

  DetectState? stateOf(String siteId) => _records[siteId]?.state;

  bool isDead(String siteId) => _records[siteId]?.dead ?? false;

  bool isUsable(String siteId) => _records[siteId]?.usable ?? false;

  /// 排序档位：有效 0、没检测过 1、失效 2。
  int rankOf(String siteId) {
    final record = _records[siteId];
    if (record == null) return 1;
    if (record.usable) return 0;
    if (record.dead) return 2;
    return 1;
  }

  List<SiteDetectRecord> get records => List.unmodifiable(_records.values);

  int get deadCount => _records.values.where((r) => r.dead).length;

  int get usableCount => _records.values.where((r) => r.usable).length;

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final value in decoded.values) {
            if (value is! Map) continue;
            final record = SiteDetectRecord.fromJson(
              value.map((k, v) => MapEntry(k.toString(), v)),
            );
            if (record != null) _records[record.siteId] = record;
          }
        }
      }
    } catch (_) {
      // 结果表读不出来就按空的来，不影响站点库与检测。
    }
    _loaded = true;
    revision.value++;
  }

  /// 记一条结果（每站出结果就落一次盘，中途退出不留白）。
  Future<void> record(DetectOutcome outcome) async {
    _records[outcome.siteId] = SiteDetectRecord.fromOutcome(outcome);
    revision.value++;
    await _persist();
  }

  Future<void> clear() async {
    if (_records.isEmpty) return;
    _records.clear();
    revision.value++;
    await _persist();
  }

  /// 只清失效记录（站卡上的「失效」角标随之撤掉）。
  Future<void> clearDead() async {
    final dead = [
      for (final entry in _records.entries)
        if (entry.value.dead) entry.key,
    ];
    if (dead.isEmpty) return;
    for (final id in dead) {
      _records.remove(id);
    }
    revision.value++;
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode({
          for (final entry in _records.entries)
            entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {
      // 落盘失败不影响本次运行时的结果展示。
    }
  }
}

/// 后台静默批量检测。
class SiteDetectBatch {
  SiteDetectBatch._();

  /// 单站超时：静默一键扫不等站方那 60-90 秒的慢超时，超了按
  /// 「无法判定」记（不打失效标记，避免离线/网络抖一下就把好站判死）。
  static const Duration defaultPerSiteTimeout = Duration(seconds: 30);

  /// 并发：源码类站要起运行时，压着跑，别把机器顶死。
  static const int defaultConcurrency = 4;

  /// 跑一轮一键检测。返回本轮结果（按完成顺序）；已有轮次在跑时
  /// 直接返回空表（按钮侧本来也会先看 [SiteDetectResults.running]）。
  static Future<List<DetectOutcome>> run(
    List<SourceEntry> targets, {
    Duration perSiteTimeout = defaultPerSiteTimeout,
    int concurrency = defaultConcurrency,
    bool Function()? isCancelled,
  }) async {
    final results = SiteDetectResults.instance;
    if (results.running.value || targets.isEmpty) return const [];
    await results.load();
    results.running.value = true;
    results.progress.value = (done: 0, total: targets.length, name: '');
    final done = <DetectOutcome>[];
    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        final index = cursor++;
        if (index >= targets.length) return;
        if (isCancelled?.call() ?? false) return;
        final entry = targets[index];
        results.progress.value = (
          done: done.length,
          total: targets.length,
          name: entry.name,
        );
        DetectOutcome outcome;
        try {
          outcome = await SourceDetectService.detect(
            entry,
            // 一键扫用快口径：结构 + 可达 + 取样，不跑搜索取样、
            // 不扫风险规则、不试播放（那三样是源检测页的深检）。
            deep: false,
            withRisk: false,
            verifyPlay: false,
          ).catchError((Object error) => _failed(entry, error))
           .timeout(
             perSiteTimeout,
             onTimeout: () => _unknown(entry, '检测超时（>${perSiteTimeout.inSeconds} 秒）'),
           );
        } catch (error) {
          outcome = _failed(entry, error);
        }
        done.add(outcome);
        results.progress.value = (
          done: done.length,
          total: targets.length,
          name: entry.name,
        );
        await results.record(outcome);
      }
    }

    try {
      final lanes = concurrency < 1
          ? 1
          : (concurrency > targets.length ? targets.length : concurrency);
      await Future.wait([for (var i = 0; i < lanes; i++) worker()]);
    } finally {
      results.running.value = false;
      results.progress.value = (done: 0, total: 0, name: '');
    }
    return done;
  }

  static DetectOutcome _unknown(SourceEntry entry, String detail) =>
      DetectOutcome(
        siteId: entry.id,
        name: entry.name,
        kindLabel: entry.kind.label,
        state: DetectState.none,
        passed: 0,
        total: 0,
        detail: detail,
        ms: 0,
        steps: const [],
      );

  static DetectOutcome _failed(SourceEntry entry, Object error) =>
      DetectOutcome(
        siteId: entry.id,
        name: entry.name,
        kindLabel: entry.kind.label,
        state: DetectState.dead,
        passed: 0,
        total: 1,
        detail: '检测出错：$error',
        ms: 0,
        steps: const [],
      );
}

/// 站点库弹窗里的站点 id → 登记表里的可检行（内置 + 自定义/导入 +
/// 网盘）。映射不到的（纯展示行、插件市场占位）返回空，调用方跳过。
List<SourceEntry> detectTargetsFor(Iterable<String> siteIds) {
  final registry = SourceRegistry.instance;
  final byId = <String, SourceEntry>{
    for (final entry in registry.custom) entry.id: entry,
    for (final entry in registry.builtinEntries()) entry.id: entry,
  };
  final seen = <String>{};
  final targets = <SourceEntry>[];
  for (final id in siteIds) {
    if (!seen.add(id)) continue;
    final entry = byId[id];
    if (entry == null) continue;
    targets.add(entry);
  }
  return targets;
}

/// 稳定分档排序：按 [rank] 升序、同档保原序（检测结果置顶用）。
List<T> stableDetectSort<T>(List<T> items, int Function(T item) rank) {
  final buckets = <int, List<T>>{};
  for (final item in items) {
    buckets.putIfAbsent(rank(item), () => <T>[]).add(item);
  }
  final keys = buckets.keys.toList()..sort();
  return [
    for (final key in keys) ...buckets[key]!,
  ];
}
