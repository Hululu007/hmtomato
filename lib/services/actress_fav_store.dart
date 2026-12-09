import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'app_log.dart';
import 'encrypted_hive.dart';
import 'fav_dashboard.dart';

/// 女优收藏存储（批 6 新收藏域）。
///
/// 此前壳里没有人物收藏：女优详情页顶栏明确「没有对应功能，不编
/// 假按钮」。本存储补上真功能：详情页星标切换、收藏大屏女优页
/// 列表/排序/取消收藏。
///
/// 身份键 = [ActressFav.nameKey]（去空白小写），不认 localId——
/// 女优库重建/换库后 id 会漂移，名字才是稳定身份；localId 只作
/// 点进作品网格的快捷定位，失效时页面按名回查。
///
/// 落盘记录带 followKind='actress' +
/// targetKey（见 [ActressFav.toJson]），关注批的 8 类对象模型
/// 合并时把本箱记录当 actress 类关注读入即可；查新基线/未读
/// 角标由关注批补，本存储不做查新。
///
/// 存储口径与 ShelfStore 一致：加密箱 + 打不开时本会话降级空箱
/// （真数据一字不动，下次启动重试），不挡启动门。
class ActressFavStore {
  ActressFavStore._();

  static final ActressFavStore instance = ActressFavStore._();

  static const boxName = 'actress_favs';
  static const _keyPrefix = 'actress_fav_v1:';

  Box<dynamic>? _box;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// 每次写入递增；女优收藏页/详情页星标据此刷新。
  ValueListenable<int> get listenable => _revision;

  bool get isReady => _openBox != null;

  Box<dynamic>? get _openBox {
    final box = _box;
    return box != null && box.isOpen ? box : null;
  }

  bool _initDegraded = false;
  bool get initDegraded => _initDegraded;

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
        '女优收藏初始化失败，本会话降级为空收藏（真数据未动，下次启动重试）',
        error: error,
        stack: stack,
      );
      _initDegraded = true;
      final dir = await EncryptedHive.degradedFallbackDir(
        segment: 'actress_favs',
      );
      _box = await Hive.openBox<dynamic>(boxName, path: dir.path);
    }
    _revision.value++;
  }

  static String keyForName(String name) =>
      '$_keyPrefix${ActressFav(name: name, addedAt: DateTime(1970), updatedAt: DateTime(1970)).nameKey}';

  bool containsName(String name) =>
      _openBox?.containsKey(keyForName(name)) ?? false;

  /// 全部收藏，最近收藏在前（页面再按所选排序档重排）。
  List<ActressFav> records() {
    final box = _openBox;
    if (box == null) return const [];
    final out = <ActressFav>[];
    for (final key in box.keys) {
      final raw = box.get(key);
      if (raw is! Map) continue;
      final fav = ActressFav.fromJson(raw);
      if (fav != null) out.add(fav);
    }
    out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return out;
  }

  ActressFav? byName(String name) {
    final raw = _openBox?.get(keyForName(name));
    return raw is Map ? ActressFav.fromJson(raw) : null;
  }

  /// 加入收藏（已在收藏里则刷新快照字段、保留原 addedAt）。
  Future<void> add(ActressFav fav) async {
    final box = _openBox;
    if (box == null) return;
    final key = keyForName(fav.name);
    final old = byName(fav.name);
    final record = old == null
        ? fav
        : ActressFav(
            name: fav.name,
            avatarUrl: fav.avatarUrl.isNotEmpty ? fav.avatarUrl : old.avatarUrl,
            localId: fav.localId != 0 ? fav.localId : old.localId,
            worksCount: fav.worksCount != 0 ? fav.worksCount : old.worksCount,
            latestWorkTitle: fav.latestWorkTitle.isNotEmpty
                ? fav.latestWorkTitle
                : old.latestWorkTitle,
            latestWorkDate: fav.latestWorkDate.isNotEmpty
                ? fav.latestWorkDate
                : old.latestWorkDate,
            addedAt: old.addedAt,
            updatedAt: fav.updatedAt,
          );
    await box.put(key, record.toJson());
    _revision.value++;
  }

  /// 切换收藏；返回切换后是否在收藏里。存储未就绪返回 false
  /// 且不假装成功（调用方据 isReady 提示）。
  Future<bool> toggle(ActressFav fav) async {
    final box = _openBox;
    if (box == null) return false;
    final key = keyForName(fav.name);
    if (box.containsKey(key)) {
      await box.delete(key);
      _revision.value++;
      return false;
    }
    await add(fav);
    return true;
  }

  Future<void> removeNames(Iterable<String> names) async {
    final box = _openBox;
    if (box == null) return;
    final keys = [for (final name in names) keyForName(name)];
    if (keys.isEmpty) return;
    await box.deleteAll(keys.where(box.containsKey));
    _revision.value++;
  }

  /// 撤销取消收藏：按原 addedAt 写回（仅内存级恢复，与书架同口径）。
  Future<void> restoreAll(Iterable<ActressFav> favs) async {
    final box = _openBox;
    if (box == null) return;
    var wrote = false;
    for (final fav in favs) {
      await box.put(keyForName(fav.name), fav.toJson());
      wrote = true;
    }
    if (wrote) _revision.value++;
  }

  /// 列表页打开时用库现数刷新快照（作品数/最近更新/头像/localId），
  /// 只更新已收藏的人、不新增；无变化不写盘不刷界面。
  Future<int> refreshSnapshots(Iterable<ActressFav> fresh) async {
    final box = _openBox;
    if (box == null) return 0;
    var changed = 0;
    for (final candidate in fresh) {
      final old = byName(candidate.name);
      if (old == null) continue;
      final merged = old.copyWith(
        avatarUrl: candidate.avatarUrl.isNotEmpty
            ? candidate.avatarUrl
            : old.avatarUrl,
        localId: candidate.localId != 0 ? candidate.localId : old.localId,
        worksCount: candidate.worksCount,
        latestWorkTitle: candidate.latestWorkTitle.isNotEmpty
            ? candidate.latestWorkTitle
            : old.latestWorkTitle,
        latestWorkDate: candidate.latestWorkDate.isNotEmpty
            ? candidate.latestWorkDate
            : old.latestWorkDate,
        updatedAt: candidate.updatedAt,
      );
      if (merged.avatarUrl == old.avatarUrl &&
          merged.localId == old.localId &&
          merged.worksCount == old.worksCount &&
          merged.latestWorkTitle == old.latestWorkTitle &&
          merged.latestWorkDate == old.latestWorkDate) {
        continue;
      }
      await box.put(keyForName(old.name), merged.toJson());
      changed++;
    }
    if (changed > 0) _revision.value++;
    return changed;
  }
}
