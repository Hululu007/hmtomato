/// 片单（Momomo79 新学批4，只取行为逻辑自写）：
/// 本地片单分类 CRUD + 站点片单增量同步引擎。
///
/// 壳现无站点片单数据源（各站收藏/片单接口未接），本文件落
/// 同步引擎 + 本地分类模型，数据源以 [PlaylistPageFetcher]
/// 注入；接站时写一个 fetcher 即可，引擎口径不变：
/// 第 1 页签名 + 总页数判变、只增不减、并发 4、
/// 429/403 降速串行重试。
library;

import 'dart:async';
import 'dart:convert';

// ------------------------------------------------------------ 本地片单分类

/// 片单里的一条（作品引用，不存播放地址——地址会过期，进详情再取）。
class PlaylistItem {
  const PlaylistItem({
    required this.id,
    required this.title,
    this.code = '',
    this.coverUrl = '',
    this.sourceLabel = '',
    this.addedAtMs = 0,
  });

  /// 稳定 id：本地条用调用方给的键，站点同步条用站点条目 id。
  final String id;
  final String title;
  final String code;
  final String coverUrl;

  /// 来源站名（本地手动添加为空）。
  final String sourceLabel;
  final int addedAtMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'code': code,
    'coverUrl': coverUrl,
    'sourceLabel': sourceLabel,
    'addedAtMs': addedAtMs,
  };

  factory PlaylistItem.fromJson(Map<String, Object?> json) => PlaylistItem(
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    code: json['code']?.toString() ?? '',
    coverUrl: json['coverUrl']?.toString() ?? '',
    sourceLabel: json['sourceLabel']?.toString() ?? '',
    addedAtMs: (json['addedAtMs'] as num?)?.toInt() ?? 0,
  );
}

/// 一个片单分类（如「想看」「已收藏」或站点同步来的片单名）。
class PlaylistCategory {
  PlaylistCategory({
    required this.id,
    required this.name,
    List<PlaylistItem>? items,
    this.remoteKey = '',
    this.syncSignature = '',
    this.syncTotalPages = 0,
  }) : items = items ?? [];

  final String id;
  String name;
  final List<PlaylistItem> items;

  /// 站点片单的远端标识（站名+片单 id）；本地分类为空。
  final String remoteKey;

  /// 上次同步的第 1 页签名与总页数（增量判变用）。
  String syncSignature;
  int syncTotalPages;

  bool get isRemote => remoteKey.isNotEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'remoteKey': remoteKey,
    'syncSignature': syncSignature,
    'syncTotalPages': syncTotalPages,
    'items': [for (final i in items) i.toJson()],
  };

  factory PlaylistCategory.fromJson(Map<String, Object?> json) =>
      PlaylistCategory(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        remoteKey: json['remoteKey']?.toString() ?? '',
        syncSignature: json['syncSignature']?.toString() ?? '',
        syncTotalPages: (json['syncTotalPages'] as num?)?.toInt() ?? 0,
        items: [
          for (final raw in (json['items'] as List? ?? const []))
            if (raw is Map) PlaylistItem.fromJson(raw.cast<String, Object?>()),
        ],
      );
}

/// 本地片单分类 CRUD（纯内存模型，落盘在 playlist_store.dart）。
class PlaylistLibrary {
  PlaylistLibrary([List<PlaylistCategory>? categories])
    : categories = categories ?? [];

  final List<PlaylistCategory> categories;

  PlaylistCategory? byId(String id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  PlaylistCategory? byRemoteKey(String remoteKey) {
    for (final c in categories) {
      if (c.remoteKey == remoteKey) return c;
    }
    return null;
  }

  /// 新建分类；同名（去空白后）已存在则返回已有那条，不建副本。
  PlaylistCategory createCategory(String name, {String? id}) {
    final trimmed = name.trim();
    for (final c in categories) {
      if (!c.isRemote && c.name.trim() == trimmed) return c;
    }
    final category = PlaylistCategory(
      id: id ?? 'local_${DateTime.now().millisecondsSinceEpoch}',
      name: trimmed,
    );
    categories.add(category);
    return category;
  }

  bool renameCategory(String id, String name) {
    final c = byId(id);
    if (c == null || name.trim().isEmpty) return false;
    c.name = name.trim();
    return true;
  }

  bool deleteCategory(String id) {
    final before = categories.length;
    categories.removeWhere((c) => c.id == id);
    return categories.length != before;
  }

  /// 往分类加条目；同 id 已在则不重复加，返回是否真加了。
  bool addItem(String categoryId, PlaylistItem item) {
    final c = byId(categoryId);
    if (c == null) return false;
    if (c.items.any((i) => i.id == item.id)) return false;
    c.items.add(item);
    return true;
  }

  bool removeItem(String categoryId, String itemId) {
    final c = byId(categoryId);
    if (c == null) return false;
    final before = c.items.length;
    c.items.removeWhere((i) => i.id == itemId);
    return c.items.length != before;
  }

  /// 条目在分类间移动（本地整理用）。
  bool moveItem(String fromCategoryId, String toCategoryId, String itemId) {
    final from = byId(fromCategoryId);
    final to = byId(toCategoryId);
    if (from == null || to == null) return false;
    final idx = from.items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return false;
    final item = from.items.removeAt(idx);
    if (!to.items.any((i) => i.id == item.id)) to.items.add(item);
    return true;
  }

  String encode() => jsonEncode({
    'v': 1,
    'categories': [for (final c in categories) c.toJson()],
  });

  factory PlaylistLibrary.decode(String raw) {
    if (raw.trim().isEmpty) return PlaylistLibrary();
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return PlaylistLibrary();
    return PlaylistLibrary([
      for (final entry in (decoded['categories'] as List? ?? const []))
        if (entry is Map)
          PlaylistCategory.fromJson(entry.cast<String, Object?>()),
    ]);
  }
}

// ------------------------------------------------------------ 增量同步引擎

/// 站点片单的一页。
class PlaylistPage {
  const PlaylistPage({required this.items, required this.totalPages});

  final List<PlaylistItem> items;

  /// 总页数（站点不给时 fetcher 回 1 或按条数估，引擎只用它判变/翻页）。
  final int totalPages;
}

/// 取页函数：page 从 1 起。抛 [PlaylistFetchException] 带状态码
/// 时引擎按 429/403 降速；抛其它异常视为本次同步失败。
typedef PlaylistPageFetcher = Future<PlaylistPage> Function(int page);

class PlaylistFetchException implements Exception {
  const PlaylistFetchException(this.statusCode, [this.message = '']);
  final int statusCode;
  final String message;

  bool get isRateLimited => statusCode == 429 || statusCode == 403;

  @override
  String toString() => 'PlaylistFetchException($statusCode) $message';
}

/// 同步结果。
class PlaylistSyncResult {
  const PlaylistSyncResult({
    required this.added,
    required this.totalAfter,
    required this.signatureChanged,
    required this.downgradedToSerial,
    required this.pagesFetched,
  });

  /// 本次新增条数（只增不减：远端删了的本地不删）。
  final int added;
  final int totalAfter;

  /// 第 1 页签名或总页数与上次不同（有变化才翻后面的页）。
  final bool signatureChanged;

  /// 是否因 429/403 降到串行。
  final bool downgradedToSerial;
  final int pagesFetched;
}

/// 第 1 页签名：条目 id 序列 + 总页数的稳定哈希（FNV-1a）。
/// 只判「变没变」，不作安全用途。
String playlistPageSignature(List<PlaylistItem> firstPage, int totalPages) {
  var hash = 0x811c9dc5;
  void mix(String s) {
    for (final unit in s.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
  }

  mix('$totalPages|');
  for (final item in firstPage) {
    mix(item.id);
    mix('|');
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// 站点片单增量同步引擎。
class PlaylistSyncEngine {
  PlaylistSyncEngine({
    this.concurrency = 4,
    this.serialDelay = const Duration(milliseconds: 800),
    Future<void> Function(Duration)? sleeper,
  }) : _sleep = sleeper ?? Future.delayed;

  /// 受控并发上限。
  final int concurrency;

  /// 降速串行后每页之间的间隔。
  final Duration serialDelay;
  final Future<void> Function(Duration) _sleep;

  /// 把远端片单增量同步进 [category]（须是 remote 分类或空分类）。
  ///
  /// 流程：先取第 1 页算签名；签名+总页数与上次一致 → 无变化，
  /// 只补第 1 页可能的新条（通常 0）即收工，不翻后面的页。
  /// 有变化 → 并发 [concurrency] 取其余页；任一页 429/403 →
  /// 剩余页降速串行（间隔 [serialDelay]）重试该页一次，
  /// 再被限流则抛错（已加的条保留，下次同步续上）。
  /// 只增不减：本地已有条永不因远端缺失被删。
  Future<PlaylistSyncResult> sync(
    PlaylistCategory category,
    PlaylistPageFetcher fetch,
  ) async {
    final first = await fetch(1);
    var pagesFetched = 1;
    final signature = playlistPageSignature(first.items, first.totalPages);
    final changed =
        signature != category.syncSignature ||
        first.totalPages != category.syncTotalPages;

    final known = category.items.map((i) => i.id).toSet();
    var added = 0;
    void absorb(List<PlaylistItem> items) {
      for (final item in items) {
        if (known.add(item.id)) {
          category.items.add(item);
          added++;
        }
      }
    }

    absorb(first.items);
    var downgraded = false;

    if (changed && first.totalPages > 1) {
      final pending = [for (var p = 2; p <= first.totalPages; p++) p];
      var cursor = 0;

      Future<void> fetchPageSerial(int page) async {
        // 降速串行：间隔后重试一次，再限流就抛。
        await _sleep(serialDelay);
        try {
          final result = await fetch(page);
          pagesFetched++;
          absorb(result.items);
        } on PlaylistFetchException catch (e) {
          if (!e.isRateLimited) rethrow;
          await _sleep(serialDelay);
          final result = await fetch(page);
          pagesFetched++;
          absorb(result.items);
        }
      }

      // 多个 worker 同时被限流时，失败页进串行队列，由第一个
      // 降速的 worker 统一串行排空，其余直接退出，页面不丢不重。
      final serialQueue = <int>[];
      var serialRunning = false;

      Future<void> worker() async {
        while (true) {
          if (downgraded) return; // 降速后由串行段接管剩余页。
          if (cursor >= pending.length) return;
          final page = pending[cursor++];
          try {
            final result = await fetch(page);
            pagesFetched++;
            absorb(result.items);
          } on PlaylistFetchException catch (e) {
            if (!e.isRateLimited) rethrow;
            downgraded = true;
            serialQueue.add(page);
            if (serialRunning) return;
            serialRunning = true;
            while (serialQueue.isNotEmpty || cursor < pending.length) {
              final next = serialQueue.isNotEmpty
                  ? serialQueue.removeAt(0)
                  : pending[cursor++];
              await fetchPageSerial(next);
            }
            return;
          }
        }
      }

      final workers = concurrency.clamp(1, pending.length);
      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    }

    category.syncSignature = signature;
    category.syncTotalPages = first.totalPages;
    return PlaylistSyncResult(
      added: added,
      totalAfter: category.items.length,
      signatureChanged: changed,
      downgradedToSerial: downgraded,
      pagesFetched: pagesFetched,
    );
  }
}
