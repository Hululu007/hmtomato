import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'app_log.dart';
import 'encrypted_hive.dart';
import 'follow_stats.dart';

/// 查新抓取器：由调用方接线到站源列表抓取（本批不内置抓取，
/// 未接线时查新走降级，不误报、不报错）。
///
/// 约定：返回该关注对象当前列表的条目 id 集（只认 id）；
/// 抛错或返回 null 一律按 [FollowCheckOutcome.degraded] 处理。
typedef FollowChecker =
    Future<FollowCheckOutcome> Function(FollowTarget target);

/// 追番关注本地存储（Momomo79 批2）。
///
/// 与 [ShelfStore] 同口径：加密箱打不开不挡启动，本会话降级为空关注；
/// 记录落盘带 `followKind` + `targetKey`（见 [FollowTarget.toMap]），
/// 与批6收藏大屏（女优收藏箱）同合并口径。
class FollowStore {
  FollowStore._();

  static final FollowStore instance = FollowStore._();

  static const boxName = 'follow_stats';
  static const _domainKey = 'follow_domain_last_v1';

  Box<dynamic>? _box;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// 查新抓取器（应用层接线；未接线时查新全部走降级）。
  FollowChecker? checker;

  /// 每次写盘递增；关注页与我的页角标从它重建。
  ValueListenable<int> get listenable => _revision;

  bool get isReady => _openBox != null;
  bool _initDegraded = false;
  bool get initDegraded => _initDegraded;

  Box<dynamic>? get _openBox {
    final box = _box;
    return box != null && box.isOpen ? box : null;
  }

  Future<void> init() async {
    if (_openBox != null && !_initDegraded) return;
    if (_initDegraded) {
      try {
        await _box?.close();
      } catch (_) {}
      _box = null;
      _initDegraded = false;
    }
    try {
      _box = await EncryptedHive.openBox<dynamic>(Hive, boxName);
    } catch (error, stack) {
      AppLog.e(
        'startup',
        '追番关注初始化失败，本会话降级为空关注（真数据未动，下次启动重试）',
        error: error,
        stack: stack,
      );
      _initDegraded = true;
      final dir = await EncryptedHive.degradedFallbackDir(segment: 'follow');
      _box = await Hive.openBox<dynamic>(boxName, path: dir.path);
    }
    _revision.value++;
  }

  List<FollowTarget> records() {
    final box = _openBox;
    if (box == null) return const [];
    final out = <FollowTarget>[];
    for (final key in box.keys) {
      if (key == _domainKey) continue;
      final raw = box.get(key);
      if (raw is! Map) continue;
      final target = FollowTarget.fromMap(raw);
      if (target != null) out.add(target);
    }
    out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return out;
  }

  int get unreadTotal => totalUnread(records());

  bool contains(FollowKind kind, String rawKey) =>
      _openBox?.containsKey(followKeyFor(kind, rawKey)) ?? false;

  /// 关注 / 取消关注（同一 kind+key 切换）。返回关注后的状态。
  Future<bool> toggle({
    required FollowKind kind,
    required String targetKey,
    required String displayName,
    String site = '',
    String domain = '',
    String path = '',
  }) async {
    final box = _openBox;
    if (box == null) return false;
    final key = followKeyFor(kind, targetKey);
    if (box.containsKey(key)) {
      await box.delete(key);
      _revision.value++;
      return false;
    }
    final target = FollowTarget(
      kind: kind,
      targetKey: normalizeTargetKey(targetKey),
      displayName: displayName.trim().isEmpty
          ? normalizeTargetKey(targetKey)
          : displayName.trim(),
      site: site,
      domain: domain,
      path: path,
      addedAt: DateTime.now(),
    );
    await box.put(key, target.toMap());
    _revision.value++;
    return true;
  }

  Future<void> remove(FollowKind kind, String rawKey) async {
    final box = _openBox;
    if (box == null) return;
    await box.delete(followKeyFor(kind, rawKey));
    _revision.value++;
  }

  Future<void> markRead(FollowKind kind, String rawKey) async {
    final box = _openBox;
    if (box == null) return;
    final key = followKeyFor(kind, rawKey);
    final raw = box.get(key);
    if (raw is! Map) return;
    final target = FollowTarget.fromMap(raw);
    if (target == null || target.unreadIds.isEmpty) return;
    await box.put(key, target.markRead().toMap());
    _revision.value++;
  }

  Future<void> markAllRead() async {
    final box = _openBox;
    if (box == null) return;
    var changed = false;
    for (final target in records()) {
      if (target.unreadIds.isEmpty) continue;
      await box.put(target.key, target.markRead().toMap());
      changed = true;
    }
    if (changed) _revision.value++;
  }

  Map<String, DateTime> _domainLast() {
    final box = _openBox;
    final raw = box?.get(_domainKey);
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        e.key.toString():
            DateTime.fromMillisecondsSinceEpoch((e.value as num?)?.toInt() ?? 0),
    };
  }

  Future<void> _saveDomainLast(Map<String, DateTime> last) async {
    final box = _openBox;
    if (box == null) return;
    await box.put(_domainKey, {
      for (final e in last.entries) e.key: e.value.millisecondsSinceEpoch,
    });
  }

  /// 查新一轮：只查到期的关注，同一域名受冷却限制。
  ///
  /// 未接线 [checker] 时全部走降级（不更新基线、不计未读），
  /// 返回实际成功比对的条数；抓取抛错同样按降级处理。
  Future<int> checkDue({DateTime? now}) async {
    final box = _openBox;
    if (box == null) return 0;
    final at = now ?? DateTime.now();
    final check = checker;
    // 未接线查新器：不做任何写盘（不标降级、不推进基线），等接线后再查。
    if (check == null) return 0;
    final domainLast = _domainLast();
    var checked = 0;
    var domainChanged = false;
    for (final target in records()) {
      if (!target.isCheckDue(at)) continue;
      if (!canCheckDomain(target.domain, domainLast, at)) continue;
      FollowCheckOutcome outcome;
      try {
        outcome = await check(target);
      } catch (_) {
        outcome = FollowCheckOutcome.degraded;
      }
      final next = target.applyCheck(outcome, at);
      await box.put(target.key, next.toMap());
      if (target.domain.isNotEmpty) {
        domainLast[target.domain] = at;
        domainChanged = true;
      }
      if (outcome.status == FollowCheckStatus.ok) checked++;
    }
    if (domainChanged) await _saveDomainLast(domainLast);
    _revision.value++;
    return checked;
  }

  /// 读入外部关注记录（批6合并点）。
  ///
  /// 批6女优收藏箱的记录本身带 `followKind` + `targetKey`；
  /// 本方法只认这两个字段 + 可选的 `displayName`/`site`/`domain`/
  /// `path`/`addedAt`，kind 非法、key 为空、已有关注的一律跳过。
  /// 返回实际新增条数（不写盘失败返回 0，不抛错）。
  Future<int> mergeExternalFollows(
    Iterable<Map<String, dynamic>> external,
  ) async {
    final box = _openBox;
    if (box == null) return 0;
    var added = 0;
    for (final raw in external) {
      final kind = FollowKind.fromKey(raw['followKind']?.toString());
      final targetKey = normalizeTargetKey(raw['targetKey']?.toString() ?? '');
      if (kind == null || targetKey.isEmpty) continue;
      final key = followKeyFor(kind, targetKey);
      if (box.containsKey(key)) continue;
      final addedAtMs = (raw['addedAt'] as num?)?.toInt();
      final target = FollowTarget(
        kind: kind,
        targetKey: targetKey,
        displayName: (raw['displayName']?.toString() ?? '').trim().isEmpty
            ? targetKey
            : raw['displayName'].toString().trim(),
        site: raw['site']?.toString() ?? '',
        domain: raw['domain']?.toString() ?? '',
        path: raw['path']?.toString() ?? '',
        addedAt: addedAtMs == null
            ? DateTime.now()
            : DateTime.fromMillisecondsSinceEpoch(addedAtMs),
      );
      await box.put(key, target.toMap());
      added++;
    }
    if (added > 0) _revision.value++;
    return added;
  }
}
